// @vitest-environment node
import {
  ChangeMessageVisibilityCommand,
  DeleteMessageCommand,
  ReceiveMessageCommand,
  type Message,
} from "@aws-sdk/client-sqs";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createQueueConsumer } from "../src/worker/queue-consumer";
import type { VideoJob } from "../src/worker/messages";

const QUEUE = "https://sqs.us-east-1.amazonaws.com/123/tes-video-jobs";
const JOB: VideoJob = { bucket: "b", key: "uploads/u/k", userId: "u", contentId: "c" };

/** SQS falso: entrega as mensagens em sequência e depois responde vazio, como um long polling. */
function fakeSqs(batches: Message[][]) {
  const sent: object[] = [];
  const send = vi.fn(async (command: object, options?: { abortSignal?: AbortSignal }) => {
    sent.push(command);
    if (command instanceof ReceiveMessageCommand) {
      const next = batches.shift();
      if (next) return { Messages: next };
      await new Promise((resolve) => options?.abortSignal?.addEventListener("abort", resolve, { once: true }));
      throw Object.assign(new Error("aborted"), { name: "AbortError" });
    }
    return {};
  });
  return { send, sent };
}

const message = (id: string): Message => ({ MessageId: id, ReceiptHandle: `rh-${id}`, Body: "{}" });

afterEach(() => vi.useRealTimers());

async function runUntil(consumer: ReturnType<typeof createQueueConsumer>, done: () => boolean) {
  const running = consumer.start();
  await vi.waitFor(() => expect(done()).toBe(true));
  await consumer.stop();
  await running;
}

describe("queue consumer", () => {
  it("processes a message and deletes it after success", async () => {
    const sqs = fakeSqs([[message("1")]]);
    const handle = vi.fn(async () => "processed");
    const consumer = createQueueConsumer({ sqs, queueUrl: QUEUE, parse: () => [JOB], handle, log: () => {} });

    await runUntil(consumer, () => sqs.sent.some((c) => c instanceof DeleteMessageCommand));

    expect(handle).toHaveBeenCalledWith(JOB);
    const receive = sqs.sent.find((c) => c instanceof ReceiveMessageCommand) as ReceiveMessageCommand;
    expect(receive.input).toMatchObject({ QueueUrl: QUEUE, MaxNumberOfMessages: 1, WaitTimeSeconds: 20 });
    const deletion = sqs.sent.find((c) => c instanceof DeleteMessageCommand) as DeleteMessageCommand;
    expect(deletion.input).toEqual({ QueueUrl: QUEUE, ReceiptHandle: "rh-1" });
  });

  it("keeps the message in the queue when processing fails", async () => {
    const sqs = fakeSqs([[message("1")]]);
    const handle = vi.fn(async () => { throw new Error("ffmpeg"); });
    const consumer = createQueueConsumer({ sqs, queueUrl: QUEUE, parse: () => [JOB], handle, log: () => {} });

    await runUntil(consumer, () => handle.mock.calls.length === 1);

    expect(sqs.sent.some((c) => c instanceof DeleteMessageCommand)).toBe(false);
  });

  it("keeps a message that cannot be parsed so it reaches the DLQ", async () => {
    const sqs = fakeSqs([[message("1")]]);
    const parse = vi.fn(() => { throw new Error("não é JSON"); });
    const consumer = createQueueConsumer({ sqs, queueUrl: QUEUE, parse, handle: vi.fn(), log: () => {} });

    await runUntil(consumer, () => parse.mock.calls.length === 1);

    expect(sqs.sent.some((c) => c instanceof DeleteMessageCommand)).toBe(false);
  });

  it("deletes messages without videos, such as the S3 test event", async () => {
    const sqs = fakeSqs([[message("1")]]);
    const handle = vi.fn();
    const consumer = createQueueConsumer({ sqs, queueUrl: QUEUE, parse: () => [], handle, log: () => {} });

    await runUntil(consumer, () => sqs.sent.some((c) => c instanceof DeleteMessageCommand));

    expect(handle).not.toHaveBeenCalled();
  });

  it("extends the visibility while a long video is processed", async () => {
    vi.useFakeTimers();
    const sqs = fakeSqs([[message("1")]]);
    let finish: () => void = () => {};
    const handle = vi.fn(() => new Promise<void>((resolve) => { finish = resolve; }));
    const consumer = createQueueConsumer({
      sqs, queueUrl: QUEUE, parse: () => [JOB], handle, heartbeatMs: 1000, visibilitySeconds: 1800, log: () => {},
    });

    const running = consumer.start();
    await vi.waitFor(() => expect(handle).toHaveBeenCalled());
    await vi.advanceTimersByTimeAsync(2500);
    finish();
    await vi.waitFor(() => expect(sqs.sent.some((c) => c instanceof DeleteMessageCommand)).toBe(true));
    await consumer.stop();
    await running;

    const extensions = sqs.sent.filter((c) => c instanceof ChangeMessageVisibilityCommand) as ChangeMessageVisibilityCommand[];
    expect(extensions).toHaveLength(2);
    expect(extensions[0].input).toEqual({ QueueUrl: QUEUE, ReceiptHandle: "rh-1", VisibilityTimeout: 1800 });
  });

  it("finishes the current video before stopping", async () => {
    const sqs = fakeSqs([[message("1")]]);
    let finish: () => void = () => {};
    const handle = vi.fn(() => new Promise<void>((resolve) => { finish = resolve; }));
    const consumer = createQueueConsumer({ sqs, queueUrl: QUEUE, parse: () => [JOB], handle, log: () => {} });

    const running = consumer.start();
    await vi.waitFor(() => expect(handle).toHaveBeenCalled());
    const stopping = consumer.stop();
    expect(sqs.sent.some((c) => c instanceof DeleteMessageCommand)).toBe(false);
    finish();
    await stopping;
    await running;

    expect(sqs.sent.some((c) => c instanceof DeleteMessageCommand)).toBe(true);
    expect(sqs.sent.filter((c) => c instanceof ReceiveMessageCommand)).toHaveLength(1);
  });

  it("waits and tries again when reading the queue fails", async () => {
    const sqs = fakeSqs([]);
    sqs.send.mockRejectedValueOnce(new Error("rede"));
    const consumer = createQueueConsumer({ sqs, queueUrl: QUEUE, parse: () => [], handle: vi.fn(), errorBackoffMs: 10, log: () => {} });

    await runUntil(consumer, () => sqs.send.mock.calls.length >= 2);
  });
});
