import "server-only";

import { randomUUID } from "node:crypto";
import {
  CopyObjectCommand,
  DeleteObjectCommand,
  GetObjectCommand,
  HeadObjectCommand,
  ListObjectsV2Command,
  PutObjectCommand,
  S3Client,
} from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import { z } from "zod";
import type { FileRecord } from "@/models/file.model";
import { validateAvatar, validateUpload } from "@/lib/media";

const envSchema = z.object({
  AWS_REGION: z.string().min(1),
  S3_BUCKET: z.string().min(1),
});

function getS3Config() {
  const parsed = envSchema.safeParse(process.env);
  if (!parsed.success) {
    throw Object.assign(new Error("S3 is not configured."), { name: "S3ConfigurationError" });
  }
  return parsed.data;
}

function getClient() {
  const { AWS_REGION } = getS3Config();
  return new S3Client({ region: AWS_REGION });
}

function userPrefix(userId: string) {
  return `uploads/${userId}/`;
}

function avatarPrefix(userId: string) {
  return `avatars/${userId}/`;
}

function assertPrefix(userId: string, key: string, prefix: string) {
  if (!key.startsWith(prefix) || key.includes("..")) {
    throw Object.assign(new Error("FORBIDDEN"), { name: "ForbiddenError" });
  }
}

export function assertKeyOwnership(userId: string, key: string) {
  assertPrefix(userId, key, userPrefix(userId));
}

export function assertAvatarOwnership(userId: string, key: string) {
  assertPrefix(userId, key, avatarPrefix(userId));
}

function safeFilename(name: string) {
  const cleaned = name.replace(/[^a-zA-Z0-9._-]+/g, "_").slice(-150);
  return cleaned || "arquivo";
}

function encodeMeta(value: string) {
  return encodeURIComponent(value);
}
function decodeMeta(value?: string) {
  if (!value) return "";
  try { return decodeURIComponent(value); } catch { return value; }
}
function parseTags(raw?: string) {
  if (!raw) return [];
  try {
    const v = JSON.parse(decodeMeta(raw));
    return Array.isArray(v) ? v.filter((t): t is string => typeof t === "string").slice(0, 20) : [];
  } catch { return []; }
}

function filenameFromKey(key: string) {
  const base = key.slice(key.lastIndexOf("/") + 1);
  const separator = base.indexOf("__");
  return separator === -1 ? base : base.slice(separator + 2);
}

export async function presignUpload(
  userId: string,
  input: { filename: string; contentType: string; size: number },
) {
  const error = validateUpload(input.contentType, input.size);
  if (error) throw Object.assign(new Error(error), { name: "UploadValidationError" });

  // shortcut: o tamanho é validado aqui, mas o PUT pré-assinado não fixa
  // Content-Length; para garantir o limite, assinar ContentLength ou usar POST policy.
  const { S3_BUCKET } = getS3Config();
  const key = `${userPrefix(userId)}${randomUUID()}__${safeFilename(input.filename)}`;
  const putUrl = await getSignedUrl(
    getClient(),
    new PutObjectCommand({ Bucket: S3_BUCKET, Key: key, ContentType: input.contentType }),
    { expiresIn: 300 },
  );
  return { putUrl, key };
}

export async function presignAvatar(
  userId: string,
  input: { filename: string; contentType: string; size: number },
) {
  const error = validateAvatar(input.contentType, input.size);
  if (error) throw Object.assign(new Error(error), { name: "UploadValidationError" });

  const { S3_BUCKET } = getS3Config();
  const key = `${avatarPrefix(userId)}${randomUUID()}__${safeFilename(input.filename)}`;
  const putUrl = await getSignedUrl(
    getClient(),
    new PutObjectCommand({ Bucket: S3_BUCKET, Key: key, ContentType: input.contentType }),
    { expiresIn: 300 },
  );
  return { putUrl, key };
}

export async function avatarViewUrl(userId: string, key: string) {
  assertAvatarOwnership(userId, key);
  const { S3_BUCKET } = getS3Config();
  return getSignedUrl(
    getClient(),
    new GetObjectCommand({ Bucket: S3_BUCKET, Key: key }),
    { expiresIn: 3600 },
  );
}

export async function avatarObject(userId: string, key: string) {
  assertAvatarOwnership(userId, key);
  const { S3_BUCKET } = getS3Config();
  const head = await getClient().send(new HeadObjectCommand({ Bucket: S3_BUCKET, Key: key }));
  return {
    contentType: head.ContentType ?? "",
    sizeBytes: head.ContentLength ?? 0,
  };
}

export async function deleteAvatar(userId: string, key: string) {
  assertAvatarOwnership(userId, key);
  const { S3_BUCKET } = getS3Config();
  await getClient().send(new DeleteObjectCommand({ Bucket: S3_BUCKET, Key: key }));
}

export async function listFiles(userId: string): Promise<FileRecord[]> {
  const { S3_BUCKET } = getS3Config();
  const client = getClient();
  const prefix = userPrefix(userId);
  const keys: string[] = [];
  let token: string | undefined;

  // shortcut: pagina todo o prefixo do usuário; suficiente para a galeria atual.
  do {
    const page = await client.send(
      new ListObjectsV2Command({ Bucket: S3_BUCKET, Prefix: prefix, ContinuationToken: token }),
    );
    for (const item of page.Contents ?? []) {
      if (item.Key) keys.push(item.Key);
    }
    token = page.NextContinuationToken;
  } while (token);

  const files = await Promise.all(
    keys.map(async (key): Promise<FileRecord | null> => {
      try {
        const head = await client.send(new HeadObjectCommand({ Bucket: S3_BUCKET, Key: key }));
        const viewUrl = await getSignedUrl(
          client,
          new GetObjectCommand({ Bucket: S3_BUCKET, Key: key }),
          { expiresIn: 3600 },
        );
        const meta = head.Metadata ?? {};
        const description = decodeMeta(meta.description);
        const tags = parseTags(meta.tags);
        return {
          id: key,
          userId,
          s3Key: key,
          filename: filenameFromKey(key),
          mimeType: head.ContentType ?? "application/octet-stream",
          sizeBytes: head.ContentLength ?? 0,
          createdAt: (head.LastModified ?? new Date()).toISOString(),
          viewUrl,
          ...(description ? { description } : {}),
          ...(tags.length ? { tags } : {}),
        };
      } catch {
        return null;
      }
    }),
  );

  return files
    .filter((file): file is FileRecord => file !== null)
    .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
}

export async function updateFileMetadata(
  userId: string,
  key: string,
  patch: { filename?: string; description?: string; tags?: string[] },
) {
  assertKeyOwnership(userId, key);
  const { S3_BUCKET } = getS3Config();
  const client = getClient();
  const head = await client.send(new HeadObjectCommand({ Bucket: S3_BUCKET, Key: key }));
  const meta = { ...(head.Metadata ?? {}) };

  let nextKey = key;
  if (patch.filename !== undefined) {
    const clean = safeFilename(patch.filename);
    if (!clean) throw Object.assign(new Error("Nome inválido."), { name: "UploadValidationError" });
    const oldBase = key.slice(key.lastIndexOf("/") + 1);
    const sep = oldBase.indexOf("__");
    const id = sep === -1 ? randomUUID() : oldBase.slice(0, sep);
    nextKey = `${userPrefix(userId)}${id}__${clean}`;
  }
  if (patch.description !== undefined) {
    const desc = patch.description.trim().slice(0, 500);
    if (desc) meta.description = encodeMeta(desc);
    else delete meta.description;
  }
  if (patch.tags !== undefined) {
    const tags = patch.tags.map((t) => t.trim()).filter(Boolean).slice(0, 20).map((t) => t.slice(0, 40));
    if (tags.length) meta.tags = encodeMeta(JSON.stringify(tags));
    else delete meta.tags;
  }

  await client.send(
    new CopyObjectCommand({
      Bucket: S3_BUCKET,
      Key: nextKey,
      CopySource: `${S3_BUCKET}/${key.split("/").map(encodeURIComponent).join("/")}`,
      Metadata: meta,
      MetadataDirective: "REPLACE",
      ContentType: head.ContentType ?? "application/octet-stream",
    }),
  );
  if (nextKey !== key) {
    await client.send(new DeleteObjectCommand({ Bucket: S3_BUCKET, Key: key }));
  }
  return { key: nextKey };
}

export async function deleteFile(userId: string, key: string) {
  assertKeyOwnership(userId, key);
  const { S3_BUCKET } = getS3Config();
  await getClient().send(new DeleteObjectCommand({ Bucket: S3_BUCKET, Key: key }));
}
