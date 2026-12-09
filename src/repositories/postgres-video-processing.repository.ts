import "server-only";

import type {
  VideoProcessingRecord,
  VideoProcessingStatus,
  VideoRendition,
} from "@/models/video-processing.model";
import type { VideoProcessingRepository } from "@/repositories/video-processing.repository";
import { getPostgresPool } from "@/lib/db/postgres";

type VideoProcessingRow = {
  user_id: string;
  content_id: string;
  source_key: string;
  status: VideoProcessingStatus;
  attempts: number;
  error: string | null;
  renditions: VideoRendition[] | null;
  thumbnail_key: string | null;
  updated_at: Date | string;
};

/** Limite do texto de erro guardado, para não registrar saídas enormes do ffmpeg. */
const MAX_ERROR_LENGTH = 1000;

function toRecord(row: VideoProcessingRow): VideoProcessingRecord {
  return {
    userId: row.user_id,
    contentId: row.content_id,
    sourceKey: row.source_key,
    status: row.status,
    attempts: row.attempts,
    error: row.error,
    renditions: row.renditions ?? [],
    thumbnailKey: row.thumbnail_key,
    updatedAt: new Date(row.updated_at).toISOString(),
  };
}

export const postgresVideoProcessingRepository: VideoProcessingRepository = {
  async find(userId, contentId) {
    const result = await getPostgresPool().query<VideoProcessingRow>(
      `SELECT user_id, content_id, source_key, status, attempts, error, renditions, thumbnail_key, updated_at
       FROM video_processing WHERE user_id = $1 AND content_id = $2`,
      [userId, contentId],
    );
    return result.rows[0] ? toRecord(result.rows[0]) : null;
  },

  async start(userId, contentId, sourceKey) {
    const result = await getPostgresPool().query<{ status: VideoProcessingStatus }>(
      `INSERT INTO video_processing (user_id, content_id, source_key, status, attempts)
       VALUES ($1, $2, $3, 'processing', 1)
       ON CONFLICT (user_id, content_id) DO UPDATE
       SET status = 'processing', attempts = video_processing.attempts + 1,
           source_key = EXCLUDED.source_key, error = NULL, updated_at = now()
       WHERE video_processing.status <> 'done'
       RETURNING status`,
      [userId, contentId, sourceKey],
    );
    return result.rows.length > 0;
  },

  async complete(userId, contentId, { renditions, thumbnailKey }) {
    await getPostgresPool().query(
      `UPDATE video_processing
       SET status = 'done', error = NULL, renditions = $3::jsonb, thumbnail_key = $4, updated_at = now()
       WHERE user_id = $1 AND content_id = $2`,
      [userId, contentId, JSON.stringify(renditions), thumbnailKey],
    );
  },

  async fail(userId, contentId, error) {
    await getPostgresPool().query(
      `UPDATE video_processing SET status = 'failed', error = $3, updated_at = now()
       WHERE user_id = $1 AND content_id = $2`,
      [userId, contentId, error.slice(0, MAX_ERROR_LENGTH)],
    );
  },

  async delete(userId, contentId) {
    await getPostgresPool().query(
      "DELETE FROM video_processing WHERE user_id = $1 AND content_id = $2",
      [userId, contentId],
    );
  },
};
