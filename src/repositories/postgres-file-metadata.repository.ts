import "server-only";

import type { ContentMetadata } from "@/models/file.model";
import type { FileMetadataRepository } from "@/repositories/file-metadata.repository";
import { getPostgresPool } from "@/lib/db/postgres";

type MetadataRow = { content_key: string; metadata: ContentMetadata };

export const postgresFileMetadataRepository: FileMetadataRepository = {
  async find(userId, key) {
    const result = await getPostgresPool().query<MetadataRow>(
      "SELECT content_key, metadata FROM file_metadata WHERE user_id = $1 AND content_key = $2",
      [userId, key],
    );
    return result.rows[0]?.metadata ?? null;
  },

  async findMany(userId, keys) {
    if (keys.length === 0) return new Map();
    const result = await getPostgresPool().query<MetadataRow>(
      "SELECT content_key, metadata FROM file_metadata WHERE user_id = $1 AND content_key = ANY($2::text[])",
      [userId, keys],
    );
    return new Map(result.rows.map((row) => [row.content_key, row.metadata]));
  },

  async save(userId, key, metadata) {
    await getPostgresPool().query(
      `INSERT INTO file_metadata (user_id, content_key, metadata)
       VALUES ($1, $2, $3::jsonb)
       ON CONFLICT (user_id, content_key) DO UPDATE
       SET metadata = file_metadata.metadata || EXCLUDED.metadata, updated_at = now()`,
      [userId, key, JSON.stringify(metadata)],
    );
  },

  async delete(userId, key) {
    await getPostgresPool().query(
      "DELETE FROM file_metadata WHERE user_id = $1 AND content_key = $2",
      [userId, key],
    );
  },

  async move(userId, oldKey, newKey) {
    await getPostgresPool().query(
      "UPDATE file_metadata SET content_key = $3, updated_at = now() WHERE user_id = $1 AND content_key = $2",
      [userId, oldKey, newKey],
    );
  },
};
