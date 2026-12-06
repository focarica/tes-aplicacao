import "server-only";

import type { ContentMetadata } from "@/models/file.model";

export interface FileMetadataRepository {
  find(userId: string, key: string): Promise<ContentMetadata | null>;
  findMany(userId: string, keys: string[]): Promise<Map<string, ContentMetadata>>;
  save(userId: string, key: string, metadata: ContentMetadata): Promise<void>;
  delete(userId: string, key: string): Promise<void>;
  move(userId: string, oldKey: string, newKey: string): Promise<void>;
}
