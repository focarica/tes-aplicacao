import { NextResponse } from "next/server";
import { z } from "zod";
import { getAuthenticatedUser } from "@/lib/auth/session";
import { assertFileExists } from "@/lib/aws/s3";
import { parseUploadKey } from "@/lib/video/keys";
import { getVideoLibrary } from "@/lib/video/app-library";

const keySchema = z.string().min(1).max(1024);

function errorName(error: unknown) {
  return error !== null && typeof error === "object" && "name" in error
    ? String((error as { name: unknown }).name)
    : "";
}

/** Estado do processamento e links das versões e da miniatura de um vídeo do usuário. */
export async function GET(request: Request) {
  const user = await getAuthenticatedUser();
  if (!user) return NextResponse.json({ error: "Não autenticado." }, { status: 401 });

  const key = keySchema.safeParse(new URL(request.url).searchParams.get("key"));
  const parts = key.success ? parseUploadKey(key.data) : null;
  if (!key.success || !parts) return NextResponse.json({ error: "Arquivo inválido." }, { status: 400 });
  if (parts.userId !== user.userId) {
    return NextResponse.json({ error: "Sem permissão para consultar este arquivo." }, { status: 403 });
  }
  if (!process.env.DATABASE_URL) {
    return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
  }

  try {
    await assertFileExists(user.userId, key.data);
    return NextResponse.json(await getVideoLibrary().describe(user.userId, parts.contentId));
  } catch (error) {
    const name = errorName(error);
    if (name === "NoSuchKey" || name === "NotFound") {
      return NextResponse.json({ error: "Arquivo não encontrado." }, { status: 404 });
    }
    if (name === "ForbiddenError") {
      return NextResponse.json({ error: "Sem permissão para consultar este arquivo." }, { status: 403 });
    }
    if (name === "S3ConfigurationError") {
      return NextResponse.json({ error: "O armazenamento não está configurado." }, { status: 500 });
    }
    if (name === "MetadataDatabaseConfigurationError") {
      return NextResponse.json({ error: "O banco de metadados não está configurado." }, { status: 503 });
    }
    console.error("get video renditions failed", error);
    return NextResponse.json({ error: "Não foi possível carregar o vídeo." }, { status: 500 });
  }
}
