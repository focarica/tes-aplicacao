import "server-only";

import type { ContentMetadata } from "@/models/file.model";

/** Metadados técnicos + campos editáveis pelo usuário, por arquivo. */
export type FileMetadataRecord = ContentMetadata & { filename?: string };

export interface FileMetadataRepository {
  find(userId: string, key: string): Promise<FileMetadataRecord | null>;
  findMany(userId: string, keys: string[]): Promise<Map<string, FileMetadataRecord>>;
  save(userId: string, key: string, metadata: FileMetadataRecord): Promise<void>;
  delete(userId: string, key: string): Promise<void>;
}
