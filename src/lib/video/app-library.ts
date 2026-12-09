import "server-only";

import { getClient, getS3Config } from "@/lib/aws/s3";
import { createS3VideoStorage } from "@/lib/aws/video-storage";
import { postgresVideoProcessingRepository } from "@/repositories/postgres-video-processing.repository";
import { createVideoLibrary } from "@/services/video-library.service";

/** Biblioteca de vídeo com a configuração da aplicação (bucket, região e banco). */
export function getVideoLibrary() {
  const { S3_BUCKET, AWS_REGION } = getS3Config();
  return createVideoLibrary({
    storage: createS3VideoStorage({ bucket: S3_BUCKET, region: AWS_REGION, client: getClient() }),
    repository: postgresVideoProcessingRepository,
  });
}
