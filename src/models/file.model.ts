/** Item exibido na galeria. Contrato de leitura, ainda sem persistência. */
export interface ContentMetadata {
  image?: {
    width?: number;
    height?: number;
    bitDepth?: number;
    resolution?: string;
    exif?: Record<string, unknown>;
  };
  video?: {
    durationSeconds?: number;
    width?: number;
    height?: number;
    frameRate?: number;
    videoCodec?: string;
    audioCodec?: string;
    bitrate?: number;
    thumbnailKey?: string;
  };
  audio?: {
    durationSeconds?: number;
    bitrate?: number;
    sampleRate?: number;
    channels?: number;
    codec?: string;
  };
  description?: string;
  tags?: string[];
  genre?: string;
}

export interface FileRecord {
  id: string;
  userId: string;
  s3Key: string;
  filename: string;
  mimeType: string;
  sizeBytes: number;
  /** Data ISO 8601 definida pelo servidor. */
  createdAt: string;
  viewUrl?: string;
  description?: string;
  tags?: string[];
  genre?: string;
  metadata?: ContentMetadata;
}
