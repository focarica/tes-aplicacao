import "server-only";

import { createReadStream, createWriteStream } from "node:fs";
import { stat } from "node:fs/promises";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import {
  DeleteObjectsCommand,
  GetObjectCommand,
  HeadObjectCommand,
  ListObjectsV2Command,
  PutObjectCommand,
  S3Client,
} from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";

/** Operações de arquivo que o processamento de vídeo usa no S3. */
export interface VideoStorage {
  head(key: string): Promise<{ contentType: string; sizeBytes: number }>;
  download(key: string, filePath: string): Promise<void>;
  upload(filePath: string, key: string, contentType: string): Promise<void>;
  deletePrefix(prefix: string): Promise<void>;
  /** Link temporário de leitura, para o navegador tocar a versão ou exibir a miniatura. */
  signedUrl(key: string, expiresInSeconds: number): Promise<string>;
}

export function createS3VideoStorage(options: { bucket: string; region: string; client?: S3Client }): VideoStorage {
  const client = options.client ?? new S3Client({ region: options.region });
  const Bucket = options.bucket;

  return {
    async head(key) {
      const head = await client.send(new HeadObjectCommand({ Bucket, Key: key }));
      return { contentType: head.ContentType ?? "", sizeBytes: head.ContentLength ?? 0 };
    },

    async download(key, filePath) {
      const object = await client.send(new GetObjectCommand({ Bucket, Key: key }));
      if (!(object.Body instanceof Readable)) {
        throw Object.assign(new Error("O S3 não devolveu o conteúdo do vídeo."), { name: "VideoDownloadError" });
      }
      await pipeline(object.Body, createWriteStream(filePath));
    },

    async upload(filePath, key, contentType) {
      const { size } = await stat(filePath);
      await client.send(new PutObjectCommand({
        Bucket,
        Key: key,
        Body: createReadStream(filePath),
        ContentLength: size,
        ContentType: contentType,
      }));
    },

    async deletePrefix(prefix) {
      let token: string | undefined;
      do {
        const page = await client.send(new ListObjectsV2Command({ Bucket, Prefix: prefix, ContinuationToken: token }));
        const objects = (page.Contents ?? []).flatMap((item) => (item.Key ? [{ Key: item.Key }] : []));
        if (objects.length) {
          await client.send(new DeleteObjectsCommand({ Bucket, Delete: { Objects: objects, Quiet: true } }));
        }
        token = page.NextContinuationToken;
      } while (token);
    },

    async signedUrl(key, expiresInSeconds) {
      return getSignedUrl(client, new GetObjectCommand({ Bucket, Key: key }), { expiresIn: expiresInSeconds });
    },
  };
}
