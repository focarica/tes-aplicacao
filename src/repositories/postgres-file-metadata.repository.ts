import "server-only";

import type { ContentMetadata } from "@/models/file.model";
import type {
  FileMetadataRecord,
  FileMetadataRepository,
} from "@/repositories/file-metadata.repository";
import { getPostgresPool } from "@/lib/db/postgres";

type MetadataRow = {
  content_key: string;
  filename: string | null;
  description: string | null;
  tags: string[] | null;
  metadata: ContentMetadata;
};

function toRecord(row: MetadataRow): FileMetadataRecord {
  return {
    ...row.metadata,
    ...(row.filename ? { filename: row.filename } : {}),
    ...(row.description ? { description: row.description } : {}),
    ...(row.tags?.length ? { tags: row.tags } : {}),
  };
}

export const postgresFileMetadataRepository: FileMetadataRepository = {
  async find(userId, key) {
    const result = await getPostgresPool().query<MetadataRow>(
      `SELECT content_key, filename, description, tags, metadata
       FROM file_metadata WHERE user_id = $1 AND content_key = $2`,
      [userId, key],
    );
    return result.rows[0] ? toRecord(result.rows[0]) : null;
  },

  async findMany(userId, keys) {
    if (keys.length === 0) return new Map();
    const result = await getPostgresPool().query<MetadataRow>(
      `SELECT content_key, filename, description, tags, metadata
       FROM file_metadata WHERE user_id = $1 AND content_key = ANY($2::text[])`,
      [userId, keys],
    );
    return new Map(result.rows.map((row) => [row.content_key, toRecord(row)]));
  },

  async save(userId, key, metadata) {
    const { filename, description, tags, ...technical } = metadata;
    await getPostgresPool().query(
      `INSERT INTO file_metadata (user_id, content_key, filename, description, tags, metadata)
       VALUES ($1, $2, $3, $4, $5, $6::jsonb)
       ON CONFLICT (user_id, content_key) DO UPDATE
       SET filename = COALESCE(EXCLUDED.filename, file_metadata.filename),
           description = COALESCE(EXCLUDED.description, file_metadata.description),
           tags = COALESCE(EXCLUDED.tags, file_metadata.tags),
           metadata = (file_metadata.metadata - 'description' - 'tags' - 'genre') || EXCLUDED.metadata,
           updated_at = now()`,
      [userId, key, filename ?? null, description ?? null, tags ?? null, JSON.stringify(technical)],
    );
  },

  async delete(userId, key) {
    await getPostgresPool().query(
      "DELETE FROM file_metadata WHERE user_id = $1 AND content_key = $2",
      [userId, key],
    );
  },
};
