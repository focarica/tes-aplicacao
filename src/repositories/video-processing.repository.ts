import "server-only";

import type { VideoProcessingRecord, VideoRendition } from "@/models/video-processing.model";

/** Persistência do estado do processamento de vídeos. */
export interface VideoProcessingRepository {
  find(userId: string, contentId: string): Promise<VideoProcessingRecord | null>;
  /**
   * Marca o vídeo como em processamento e conta mais uma tentativa.
   * Devolve false, sem alterar nada, se o vídeo já foi processado.
   */
  start(userId: string, contentId: string, sourceKey: string): Promise<boolean>;
  complete(
    userId: string,
    contentId: string,
    result: { renditions: VideoRendition[]; thumbnailKey: string | null },
  ): Promise<void>;
  fail(userId: string, contentId: string, error: string): Promise<void>;
  delete(userId: string, contentId: string): Promise<void>;
}
