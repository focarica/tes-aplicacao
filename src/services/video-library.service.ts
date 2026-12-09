import "server-only";

import type { VideoProcessingStatus } from "@/models/video-processing.model";
import type { VideoProcessingRepository } from "@/repositories/video-processing.repository";
import type { VideoStorage } from "@/lib/aws/video-storage";
import { processedPrefix } from "@/lib/video/keys";

/** Validade dos links das versões e da miniatura, igual à dos links da galeria. */
const LINK_SECONDS = 3600;

export interface PlayableRendition {
  quality: string;
  width: number;
  height: number;
  url: string;
}

/** O que a aplicação mostra sobre um vídeo; "pending" quando nenhum worker o pegou ainda. */
export interface VideoDescription {
  status: VideoProcessingStatus | "pending";
  renditions: PlayableRendition[];
  thumbnailUrl: string | null;
}

/** Consulta do lado da aplicação: estado e links das versões geradas pelos workers. */
export function createVideoLibrary(deps: { storage: VideoStorage; repository: VideoProcessingRepository }) {
  async function describe(userId: string, contentId: string): Promise<VideoDescription> {
    const record = await deps.repository.find(userId, contentId);
    if (!record) return { status: "pending", renditions: [], thumbnailUrl: null };
    if (record.status !== "done") return { status: record.status, renditions: [], thumbnailUrl: null };

    // Só assina chaves da pasta do próprio vídeo, mesmo que o banco traga outra coisa.
    const prefix = processedPrefix(userId, contentId);
    const owned = (key: string | null): key is string => !!key && key.startsWith(prefix) && !key.includes("..");

    const renditions = await Promise.all(
      record.renditions
        .filter((rendition) => owned(rendition.key))
        .map(async ({ quality, width, height, key }) => ({
          quality,
          width,
          height,
          url: await deps.storage.signedUrl(key, LINK_SECONDS),
        })),
    );
    const thumbnailUrl = owned(record.thumbnailKey) ? await deps.storage.signedUrl(record.thumbnailKey, LINK_SECONDS) : null;
    return { status: "done", renditions, thumbnailUrl };
  }

  /** Apaga as versões, a miniatura e o estado de um vídeo excluído pelo usuário. */
  async function remove(userId: string, contentId: string) {
    await deps.storage.deletePrefix(processedPrefix(userId, contentId));
    await deps.repository.delete(userId, contentId);
  }

  return { describe, remove };
}

export type VideoLibrary = ReturnType<typeof createVideoLibrary>;
