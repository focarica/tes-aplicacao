import {
  ChangeMessageVisibilityCommand,
  DeleteMessageCommand,
  ReceiveMessageCommand,
  type Message,
} from "@aws-sdk/client-sqs";
import type { VideoJob } from "@/worker/messages";

type QueueCommand = ReceiveMessageCommand | DeleteMessageCommand | ChangeMessageVisibilityCommand;

/** O que o consumidor usa do cliente SQS; o SQSClient do SDK atende a este contrato. */
export interface QueueClient {
  send(command: QueueCommand, options?: { abortSignal?: AbortSignal }): Promise<{ Messages?: Message[] }>;
}

export interface QueueConsumerOptions {
  sqs: QueueClient;
  queueUrl: string;
  parse: (body: string) => VideoJob[];
  handle: (job: VideoJob) => Promise<unknown>;
  /** Novo prazo de visibilidade a cada renovação; igual ao da fila (30 min). */
  visibilitySeconds?: number;
  /** Intervalo das renovações, bem menor que o prazo, para a mensagem não reaparecer no meio da conversão. */
  heartbeatMs?: number;
  waitTimeSeconds?: number;
  /** Espera depois de um erro ao ler a fila, para não girar em falso. */
  errorBackoffMs?: number;
  log?: (message: string, details?: Record<string, unknown>) => void;
}

function sleep(ms: number, signal: AbortSignal) {
  return new Promise<void>((resolve) => {
    const timer = setTimeout(resolve, ms);
    signal.addEventListener("abort", () => { clearTimeout(timer); resolve(); }, { once: true });
  });
}

/**
 * Lê a fila uma mensagem por vez, com long polling. Apaga a mensagem só depois de processá-la;
 * em caso de erro ela volta à fila e, após o limite de tentativas, segue para a DLQ.
 */
export function createQueueConsumer(options: QueueConsumerOptions) {
  const visibilitySeconds = options.visibilitySeconds ?? 1800;
  const heartbeatMs = options.heartbeatMs ?? 5 * 60 * 1000;
  const waitTimeSeconds = options.waitTimeSeconds ?? 20;
  const errorBackoffMs = options.errorBackoffMs ?? 5000;
  const log = options.log ?? ((message, details) => console.log(`[worker] ${message}`, details ?? {}));
  const abort = new AbortController();
  let running: Promise<void> | undefined;

  async function processMessage(message: Message) {
    const receipt = message.ReceiptHandle;
    if (!receipt) return;
    const heartbeat = setInterval(() => {
      options.sqs.send(new ChangeMessageVisibilityCommand({
        QueueUrl: options.queueUrl,
        ReceiptHandle: receipt,
        VisibilityTimeout: visibilitySeconds,
      })).catch((error: unknown) => log("falha ao renovar a visibilidade", { error: String(error) }));
    }, heartbeatMs);

    try {
      const jobs = options.parse(message.Body ?? "");
      for (const job of jobs) {
        const outcome = await options.handle(job);
        log("mensagem tratada", { key: job.key, outcome });
      }
      await options.sqs.send(new DeleteMessageCommand({ QueueUrl: options.queueUrl, ReceiptHandle: receipt }));
    } catch (error) {
      // Não apaga: a mensagem reaparece depois do prazo de visibilidade e conta como nova tentativa.
      log("falha ao processar a mensagem; ela voltará à fila", { messageId: message.MessageId, error: String(error) });
    } finally {
      clearInterval(heartbeat);
    }
  }

  async function loop() {
    while (!abort.signal.aborted) {
      let messages: Message[] = [];
      try {
        const response = await options.sqs.send(
          new ReceiveMessageCommand({
            QueueUrl: options.queueUrl,
            MaxNumberOfMessages: 1,
            WaitTimeSeconds: waitTimeSeconds,
          }),
          { abortSignal: abort.signal },
        );
        messages = response.Messages ?? [];
      } catch (error) {
        if (abort.signal.aborted) break;
        log("falha ao ler a fila", { error: String(error) });
        await sleep(errorBackoffMs, abort.signal);
        continue;
      }
      // Uma mensagem já recebida é terminada mesmo durante o encerramento.
      for (const message of messages) await processMessage(message);
    }
  }

  return {
    start() {
      running ??= loop();
      return running;
    },
    /** Para de buscar mensagens e espera a mensagem atual terminar. */
    async stop() {
      abort.abort();
      await running;
    },
  };
}
