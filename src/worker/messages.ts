import { parseUploadKey } from "@/lib/video/keys";

/** Um vídeo a processar, extraído de uma notificação do S3. */
export interface VideoJob {
  bucket: string;
  key: string;
  userId: string;
  contentId: string;
}

type S3Record = {
  eventName?: unknown;
  s3?: { bucket?: { name?: unknown }; object?: { key?: unknown } };
};

/** O S3 codifica a chave na notificação: espaço vira "+" e o resto segue o encoding de URL. */
function decodeKey(raw: string) {
  try {
    return decodeURIComponent(raw.replace(/\+/g, " "));
  } catch {
    return null;
  }
}

/**
 * Lê o corpo de uma mensagem da fila (notificação do S3) e devolve os vídeos a processar.
 * Ignora o s3:TestEvent, eventos que não são de criação e chaves fora de uploads/.
 * Lança erro só quando o corpo não é JSON, para a mensagem ir à DLQ em vez de sumir.
 */
export function parseQueueMessage(body: string): VideoJob[] {
  let payload: unknown;
  try {
    payload = JSON.parse(body);
  } catch {
    throw Object.assign(new Error("Mensagem da fila não é JSON."), { name: "InvalidQueueMessage" });
  }

  const records = (payload as { Records?: unknown })?.Records;
  if (!Array.isArray(records)) return [];

  const jobs: VideoJob[] = [];
  for (const record of records as S3Record[]) {
    if (typeof record.eventName !== "string" || !record.eventName.startsWith("ObjectCreated:")) continue;
    const bucket = record.s3?.bucket?.name;
    const rawKey = record.s3?.object?.key;
    if (typeof bucket !== "string" || typeof rawKey !== "string") continue;
    const key = decodeKey(rawKey);
    const parts = key ? parseUploadKey(key) : null;
    if (key && parts) jobs.push({ bucket, key, ...parts });
  }
  return jobs;
}
