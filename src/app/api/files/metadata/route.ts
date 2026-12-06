import { NextResponse } from "next/server";
import { z } from "zod";
import { getAuthenticatedUser } from "@/lib/auth/session";
import { assertFileExists } from "@/lib/aws/s3";
import { postgresFileMetadataRepository } from "@/repositories/postgres-file-metadata.repository";

const positive = z.number().finite().positive().optional();
const schema = z.object({
  image: z.object({
    width: positive,
    height: positive,
    bitDepth: positive,
    resolution: z.string().max(100).optional(),
    exif: z.record(z.string(), z.unknown()).optional(),
  }).optional(),
  video: z.object({
    durationSeconds: positive,
    width: positive,
    height: positive,
    frameRate: positive,
    videoCodec: z.string().max(100).optional(),
    audioCodec: z.string().max(100).optional(),
    bitrate: positive,
    thumbnailKey: z.string().max(1024).optional(),
  }).optional(),
  audio: z.object({
    durationSeconds: positive,
    bitrate: positive,
    sampleRate: positive,
    channels: positive,
    codec: z.string().max(100).optional(),
  }).optional(),
  description: z.string().max(500).optional(),
  tags: z.array(z.string().trim().min(1).max(40)).max(20).optional(),
  genre: z.string().trim().max(100).optional(),
});
const keySchema = z.string().min(1).max(1024);

function errorName(error: unknown) {
  return error !== null && typeof error === "object" && "name" in error
    ? String((error as { name: unknown }).name)
    : "";
}

function keyFrom(request: Request) {
  return keySchema.safeParse(new URL(request.url).searchParams.get("key"));
}

export async function GET(request: Request) {
  const user = await getAuthenticatedUser();
  if (!user) return NextResponse.json({ error: "Não autenticado." }, { status: 401 });
  const key = keyFrom(request);
  if (!key.success) return NextResponse.json({ error: "Arquivo inválido." }, { status: 400 });

  try {
    await assertFileExists(user.userId, key.data);
    return NextResponse.json({
      metadata: await postgresFileMetadataRepository.find(user.userId, key.data) ?? {},
    });
  } catch (error) {
    if (errorName(error) === "NoSuchKey" || errorName(error) === "NotFound") {
      return NextResponse.json({ error: "Arquivo não encontrado." }, { status: 404 });
    }
    if (errorName(error) === "ForbiddenError") {
      return NextResponse.json({ error: "Sem permissão para consultar este arquivo." }, { status: 403 });
    }
    if (errorName(error) === "S3ConfigurationError") {
      return NextResponse.json({ error: "O armazenamento não está configurado." }, { status: 500 });
    }
    if (errorName(error) === "MetadataDatabaseConfigurationError") {
      return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
    }
    console.error("get file metadata failed", error);
    return NextResponse.json({ error: "Não foi possível carregar os metadados." }, { status: 500 });
  }
}

export async function PUT(request: Request) {
  const user = await getAuthenticatedUser();
  if (!user) return NextResponse.json({ error: "Não autenticado." }, { status: 401 });
  const key = keyFrom(request);
  if (!key.success) return NextResponse.json({ error: "Arquivo inválido." }, { status: 400 });

  const body = schema.safeParse(await request.json().catch(() => null));
  if (!body.success) {
    return NextResponse.json({ error: body.error.issues[0]?.message ?? "Metadados inválidos." }, { status: 400 });
  }
  if (JSON.stringify(body.data).length > 200_000) {
    return NextResponse.json({ error: "Metadados muito grandes." }, { status: 400 });
  }

  try {
    await assertFileExists(user.userId, key.data);
    await postgresFileMetadataRepository.save(user.userId, key.data, body.data);
    return NextResponse.json({ ok: true });
  } catch (error) {
    if (errorName(error) === "NoSuchKey" || errorName(error) === "NotFound") {
      return NextResponse.json({ error: "Arquivo não encontrado." }, { status: 404 });
    }
    if (errorName(error) === "ForbiddenError") {
      return NextResponse.json({ error: "Sem permissão para alterar este arquivo." }, { status: 403 });
    }
    if (errorName(error) === "S3ConfigurationError") {
      return NextResponse.json({ error: "O armazenamento não está configurado." }, { status: 500 });
    }
    if (errorName(error) === "MetadataDatabaseConfigurationError") {
      return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
    }
    console.error("save file metadata failed", error);
    return NextResponse.json({ error: "Não foi possível salvar os metadados." }, { status: 500 });
  }
}
