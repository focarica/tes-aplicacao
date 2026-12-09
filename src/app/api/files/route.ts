import { NextResponse } from "next/server";
import { z } from "zod";
import { getAuthenticatedUser } from "@/lib/auth/session";
import { assertFileExists, deleteFile, listFiles } from "@/lib/aws/s3";
import { postgresFileMetadataRepository } from "@/repositories/postgres-file-metadata.repository";
import { parseUploadKey } from "@/lib/video/keys";
import { getVideoLibrary } from "@/lib/video/app-library";

const keySchema = z.string().min(1).max(1024);
const patchSchema = z.object({
  filename: z.string().trim().min(1).max(150).optional(),
  description: z.string().max(500).optional(),
  tags: z.array(z.string().trim().min(1).max(40)).max(20).optional(),
}).refine((b) => b.filename !== undefined || b.description !== undefined || b.tags !== undefined, {
  message: "Nada para atualizar.",
});

function errorName(error: unknown) {
  return error !== null && typeof error === "object" && "name" in error
    ? String((error as { name: unknown }).name)
    : "";
}

export async function GET() {
  const user = await getAuthenticatedUser();
  if (!user) {
    return NextResponse.json({ error: "Não autenticado." }, { status: 401 });
  }

  try {
    const files = await listFiles(user.userId);
    if (!process.env.DATABASE_URL) return NextResponse.json({ files });
    const metadataByKey = await postgresFileMetadataRepository.findMany(
      user.userId,
      files.map((file) => file.s3Key),
    );
    return NextResponse.json({
      files: files.map((file) => {
        const metadata = metadataByKey.get(file.s3Key);
        return {
          ...file,
          ...(metadata?.filename ? { filename: metadata.filename } : {}),
          ...(metadata?.description ? { description: metadata.description } : {}),
          ...(metadata?.tags?.length ? { tags: metadata.tags } : {}),
          ...(metadata ? { metadata } : {}),
        };
      }),
    });
  } catch (error) {
    if (errorName(error) === "S3ConfigurationError") {
      return NextResponse.json({ error: "O armazenamento não está configurado." }, { status: 500 });
    }
    if (errorName(error) === "MetadataDatabaseConfigurationError") {
      return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
    }
    console.error("list files failed", error);
    return NextResponse.json({ error: "Não foi possível carregar os arquivos." }, { status: 500 });
  }
}

export async function DELETE(request: Request) {
  const user = await getAuthenticatedUser();
  if (!user) {
    return NextResponse.json({ error: "Não autenticado." }, { status: 401 });
  }

  const key = new URL(request.url).searchParams.get("key");
  const parsed = keySchema.safeParse(key);
  if (!parsed.success) {
    return NextResponse.json({ error: "Arquivo inválido." }, { status: 400 });
  }

  try {
    await deleteFile(user.userId, parsed.data);
    if (process.env.DATABASE_URL) await postgresFileMetadataRepository.delete(user.userId, parsed.data);
    const video = parseUploadKey(parsed.data);
    if (video && process.env.DATABASE_URL) {
      // Versões geradas pelos workers; uma falha aqui não desfaz a exclusão do original.
      await getVideoLibrary().remove(user.userId, video.contentId)
        .catch((error: unknown) => console.error("remove processed video failed", error));
    }
    return NextResponse.json({ ok: true });
  } catch (error) {
    if (errorName(error) === "ForbiddenError") {
      return NextResponse.json({ error: "Sem permissão para excluir este arquivo." }, { status: 403 });
    }
    if (errorName(error) === "S3ConfigurationError") {
      return NextResponse.json({ error: "O armazenamento não está configurado." }, { status: 500 });
    }
    if (errorName(error) === "MetadataDatabaseConfigurationError") {
      return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
    }
    console.error("delete file failed", error);
    return NextResponse.json({ error: "Não foi possível excluir o arquivo." }, { status: 500 });
  }
}

export async function PATCH(request: Request) {
  const user = await getAuthenticatedUser();
  if (!user) {
    return NextResponse.json({ error: "Não autenticado." }, { status: 401 });
  }

  const key = new URL(request.url).searchParams.get("key");
  const keyParsed = keySchema.safeParse(key);
  if (!keyParsed.success) {
    return NextResponse.json({ error: "Arquivo inválido." }, { status: 400 });
  }

  const body = patchSchema.safeParse(await request.json().catch(() => null));
  if (!body.success) {
    return NextResponse.json({ error: body.error.issues[0]?.message ?? "Dados inválidos." }, { status: 400 });
  }

  if (!process.env.DATABASE_URL) {
    return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
  }

  try {
    await assertFileExists(user.userId, keyParsed.data);
    await postgresFileMetadataRepository.save(user.userId, keyParsed.data, body.data);
    return NextResponse.json({ ok: true, key: keyParsed.data });
  } catch (error) {
    const name = errorName(error);
    if (name === "NoSuchKey" || name === "NotFound") {
      return NextResponse.json({ error: "Arquivo não encontrado." }, { status: 404 });
    }
    if (name === "ForbiddenError") {
      return NextResponse.json({ error: "Sem permissão para alterar este arquivo." }, { status: 403 });
    }
    if (name === "S3ConfigurationError") {
      return NextResponse.json({ error: "O armazenamento não está configurado." }, { status: 500 });
    }
    if (name === "MetadataDatabaseConfigurationError") {
      return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
    }
    console.error("update file metadata failed", error);
    return NextResponse.json({ error: "Não foi possível atualizar o arquivo." }, { status: 500 });
  }
}
