/** Estado do processamento assíncrono de um vídeo pelos workers. */
export type VideoProcessingStatus = "pending" | "processing" | "done" | "failed";

/** Versão gerada a partir do vídeo original. */
export interface VideoRendition {
  /** Rótulo exibido ao usuário, por exemplo "720p". */
  quality: string;
  key: string;
  width: number;
  height: number;
}

export interface VideoProcessingRecord {
  userId: string;
  contentId: string;
  sourceKey: string;
  status: VideoProcessingStatus;
  attempts: number;
  error: string | null;
  renditions: VideoRendition[];
  thumbnailKey: string | null;
  updatedAt: string;
}
