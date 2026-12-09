/**
 * Worker de processamento de vídeo.
 *   node dist/worker.mjs                 consome a fila VIDEO_QUEUE_URL até receber SIGTERM/SIGINT
 *   node dist/worker.mjs --key <chave>   processa um único vídeo, sem fila (testes e reprocessamento)
 * Credenciais AWS vêm da cadeia padrão do SDK (IAM Role na EC2, perfil local no desenvolvimento).
 */
import { SQSClient } from "@aws-sdk/client-sqs";
import { z } from "zod";
import { createS3VideoStorage } from "@/lib/aws/video-storage";
import { getPostgresPool } from "@/lib/db/postgres";
import { parseUploadKey } from "@/lib/video/keys";
import { postgresVideoProcessingRepository } from "@/repositories/postgres-video-processing.repository";
import { createVideoProcessingService } from "@/services/video-processing.service";
import { createFfmpegTranscoder, parseRenditionPresets } from "@/worker/ffmpeg";
import { parseQueueMessage } from "@/worker/messages";
import { createQueueConsumer } from "@/worker/queue-consumer";

/** Variável vazia (como no .env.example) conta como não informada. */
const blankAsMissing = (value: unknown) => (value === "" ? undefined : value);

const envSchema = z.object({
  AWS_REGION: z.string().min(1),
  S3_BUCKET: z.string().min(1),
  DATABASE_URL: z.string().min(1),
  VIDEO_QUEUE_URL: z.preprocess(blankAsMissing, z.string().url().optional()),
  VIDEO_RENDITIONS: z.preprocess(blankAsMissing, z.string().optional()),
  VIDEO_WORK_DIR: z.preprocess(blankAsMissing, z.string().min(1).default("/tmp/tes-video")),
  FFMPEG_PATH: z.preprocess(blankAsMissing, z.string().min(1).default("ffmpeg")),
  FFPROBE_PATH: z.preprocess(blankAsMissing, z.string().min(1).default("ffprobe")),
});

function log(message: string, details: Record<string, unknown> = {}) {
  console.log(JSON.stringify({ time: new Date().toISOString(), message, ...details }));
}

function keyArgument(argv: string[]) {
  const index = argv.indexOf("--key");
  return index === -1 ? undefined : argv[index + 1];
}

async function main() {
  const parsed = envSchema.safeParse(process.env);
  if (!parsed.success) {
    const missing = parsed.error.issues.map((issue) => issue.path.join(".")).join(", ");
    throw new Error(`Configuração do worker incompleta: ${missing}`);
  }
  const env = parsed.data;

  const service = createVideoProcessingService({
    storage: createS3VideoStorage({ bucket: env.S3_BUCKET, region: env.AWS_REGION }),
    transcoder: createFfmpegTranscoder({ ffmpeg: env.FFMPEG_PATH, ffprobe: env.FFPROBE_PATH }),
    repository: postgresVideoProcessingRepository,
    presets: parseRenditionPresets(env.VIDEO_RENDITIONS),
    workDir: env.VIDEO_WORK_DIR,
    log,
  });

  const singleKey = keyArgument(process.argv);
  if (singleKey) {
    const parts = parseUploadKey(singleKey);
    if (!parts) throw new Error(`Chave fora de uploads/{userId}/{uuid}__{nome}: ${singleKey}`);
    log("processamento único", { key: singleKey, outcome: await service.process({ key: singleKey, ...parts }) });
    return;
  }

  if (!env.VIDEO_QUEUE_URL) throw new Error("Defina VIDEO_QUEUE_URL ou use --key <chave>.");
  const consumer = createQueueConsumer({
    sqs: new SQSClient({ region: env.AWS_REGION }),
    queueUrl: env.VIDEO_QUEUE_URL,
    parse: parseQueueMessage,
    handle: async (job) => {
      // Só processa o bucket configurado: a fila não deve trazer outro, mas o worker não confia nisso.
      if (job.bucket !== env.S3_BUCKET) return "other-bucket";
      return service.process(job);
    },
    log,
  });

  const shutdown = (signal: string) => {
    log("encerrando após o vídeo atual", { signal });
    void consumer.stop();
  };
  process.once("SIGTERM", () => shutdown("SIGTERM"));
  process.once("SIGINT", () => shutdown("SIGINT"));

  log("worker iniciado", { queue: env.VIDEO_QUEUE_URL });
  await consumer.start();
  log("worker encerrado");
}

main()
  .catch((error: unknown) => {
    log("erro fatal", { error: error instanceof Error ? error.message : String(error) });
    process.exitCode = 1;
  })
  .finally(async () => {
    if (!process.env.DATABASE_URL) return;
    await getPostgresPool().end().catch(() => {});
  });
