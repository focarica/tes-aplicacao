/**
 * Chaves do S3 usadas no processamento de vídeo. Sem dependências de servidor,
 * para servir tanto à aplicação quanto ao worker.
 */

const UPLOAD_KEY = /^uploads\/([^/]+)\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})__[^/]+$/i;

export interface UploadKeyParts {
  userId: string;
  /** UUID gerado no upload; não muda quando o arquivo é renomeado. */
  contentId: string;
}

/** Extrai dono e UUID de `uploads/{userId}/{uuid}__{nome}`; devolve null para outras chaves. */
export function parseUploadKey(key: string): UploadKeyParts | null {
  if (key.includes("..")) return null;
  const match = UPLOAD_KEY.exec(key);
  if (!match) return null;
  return { userId: match[1], contentId: match[2].toLowerCase() };
}

/** Pasta das versões e da miniatura de um vídeo. */
export function processedPrefix(userId: string, contentId: string) {
  return `processed/${userId}/${contentId}/`;
}
