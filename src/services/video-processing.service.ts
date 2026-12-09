import "server-only";

import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import type { VideoRendition } from "@/models/video-processing.model";
import type { VideoProcessingRepository } from "@/repositories/video-processing.repository";
import type { VideoStorage } from "@/lib/aws/video-storage";
import { processedPrefix } from "@/lib/video/keys";
import { planRenditions, type RenditionPreset, type VideoTranscoder } from "@/worker/ffmpeg";

export interface VideoProcessingJob {
  key: string;
  userId: string;
  contentId: string;
}

/** Resultado de um processamento; só erros passageiros são lançados, para a fila tentar de novo. */
export type VideoProcessingOutcome =
  | "processed"
  | "already-done"
  | "not-a-video"
  | "source-missing"
  | "invalid-video";

export interface VideoProcessingDependencies {
  storage: VideoStorage;
  transcoder: VideoTranscoder;
  repository: VideoProcessingRepository;
  presets: RenditionPreset[];
  workDir: string;
  log?: (message: string, details?: Record<string, unknown>) => void;
}

function errorName(error: unknown) {
  return error !== null && typeof error === "object" && "name" in error ? String((error as { name: unknown }).name) : "";
}

function errorMessage(error: unknown) {
  return error instanceof Error ? error.message : String(error);
}

/** Orquestra o processamento de um vídeo: baixa, converte, envia e registra. Independente de SQS e HTTP. */
export function createVideoProcessingService(deps: VideoProcessingDependencies) {
  const log = deps.log ?? ((message, details) => console.log(`[video] ${message}`, details ?? {}));

  async function process(job: VideoProcessingJob): Promise<VideoProcessingOutcome> {
    const current = await deps.repository.find(job.userId, job.contentId);
    if (current?.status === "done") return "already-done";

    let head: { contentType: string; sizeBytes: number };
    try {
      head = await deps.storage.head(job.key);
    } catch (error) {
      // Apagado antes de ser processado: não há o que tentar de novo.
      if (errorName(error) === "NotFound" || errorName(error) === "NoSuchKey") return "source-missing";
      throw error;
    }
    if (!head.contentType.startsWith("video/")) return "not-a-video";

    if (!(await deps.repository.start(job.userId, job.contentId, job.key))) return "already-done";

    await mkdir(deps.workDir, { recursive: true });
    const dir = await mkdtemp(join(deps.workDir, "job-"));
    try {
      const input = join(dir, "source");
      await deps.storage.download(job.key, input);
      const source = await deps.transcoder.probe(input);
      const prefix = processedPrefix(job.userId, job.contentId);

      const renditions: VideoRendition[] = [];
      for (const preset of planRenditions(source, deps.presets)) {
        const output = join(dir, `${preset.quality}.mp4`);
        const size = await deps.transcoder.rendition(input, output, source, preset);
        const key = `${prefix}${preset.quality}.mp4`;
        await deps.storage.upload(output, key, "video/mp4");
        renditions.push({ quality: preset.quality, key, ...size });
      }

      let thumbnailKey: string | null = null;
      try {
        const output = join(dir, "thumb.jpg");
        await deps.transcoder.thumbnail(input, output, source);
        thumbnailKey = `${prefix}thumb.jpg`;
        await deps.storage.upload(output, thumbnailKey, "image/jpeg");
      } catch (error) {
        // A miniatura é complemento: sem ela, as versões continuam válidas.
        thumbnailKey = null;
        log("miniatura não gerada", { key: job.key, error: errorMessage(error) });
      }

      await deps.repository.complete(job.userId, job.contentId, { renditions, thumbnailKey });
      log("vídeo processado", { key: job.key, renditions: renditions.map((r) => r.quality) });
      return "processed";
    } catch (error) {
      await deps.repository.fail(job.userId, job.contentId, errorMessage(error)).catch(() => {});
      if (errorName(error) === "NotAVideoError") return "invalid-video";
      throw error;
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }

  /** Apaga as versões, a miniatura e o estado de um vídeo excluído. */
  async function remove(userId: string, contentId: string) {
    await deps.storage.deletePrefix(processedPrefix(userId, contentId));
    await deps.repository.delete(userId, contentId);
  }

  return { process, remove };
}

export type VideoProcessingService = ReturnType<typeof createVideoProcessingService>;
