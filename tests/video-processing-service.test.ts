// @vitest-environment node
import { existsSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";
import type { VideoProcessingRecord } from "../src/models/video-processing.model";
import type { VideoProcessingRepository } from "../src/repositories/video-processing.repository";
import type { VideoStorage } from "../src/lib/aws/video-storage";
import type { ProbeResult, VideoTranscoder } from "../src/worker/ffmpeg";
import { DEFAULT_PRESETS } from "../src/worker/ffmpeg";
import { createVideoProcessingService } from "../src/services/video-processing.service";

const CONTENT = "0f8fad5b-d9cb-469f-a165-70867728950e";
const JOB = { key: `uploads/user-1/${CONTENT}__ferias.mp4`, userId: "user-1", contentId: CONTENT };
const PREFIX = `processed/user-1/${CONTENT}/`;
const HD: ProbeResult = { width: 1280, height: 720, durationSeconds: 10, hasAudio: true };

const workDir = mkdtempSync(join(tmpdir(), "tes-video-service-"));
afterAll(() => rmSync(workDir, { recursive: true, force: true }));

function fakeStorage(contentType = "video/mp4") {
  return {
    head: vi.fn(async () => ({ contentType, sizeBytes: 100 })),
    download: vi.fn(async (_key: string, path: string) => writeFile(path, "video")),
    upload: vi.fn<VideoStorage["upload"]>(async () => {}),
    deletePrefix: vi.fn(async () => {}),
    signedUrl: vi.fn(async (key: string) => `https://signed/${key}`),
  } satisfies VideoStorage;
}

function fakeTranscoder(source = HD) {
  return {
    probe: vi.fn(async () => source),
    rendition: vi.fn(async (_in: string, out: string, _src: ProbeResult, preset: { height: number }) => {
      await writeFile(out, "x");
      return { width: Math.round((preset.height * 16) / 9 / 2) * 2, height: preset.height };
    }),
    thumbnail: vi.fn(async (_in: string, out: string) => writeFile(out, "jpg")),
  } satisfies VideoTranscoder;
}

function fakeRepository(existing: Partial<VideoProcessingRecord> | null = null) {
  return {
    find: vi.fn(async () => (existing ? (existing as VideoProcessingRecord) : null)),
    start: vi.fn(async () => true),
    complete: vi.fn<VideoProcessingRepository["complete"]>(async () => {}),
    fail: vi.fn(async () => {}),
    delete: vi.fn(async () => {}),
  } satisfies VideoProcessingRepository;
}

function setup(overrides: {
  storage?: ReturnType<typeof fakeStorage>;
  transcoder?: ReturnType<typeof fakeTranscoder>;
  repository?: ReturnType<typeof fakeRepository>;
} = {}) {
  const storage = overrides.storage ?? fakeStorage();
  const transcoder = overrides.transcoder ?? fakeTranscoder();
  const repository = overrides.repository ?? fakeRepository();
  const service = createVideoProcessingService({ storage, transcoder, repository, presets: DEFAULT_PRESETS, workDir, log: () => {} });
  return { service, storage, transcoder, repository };
}

beforeEach(() => vi.clearAllMocks());

describe("video processing service", () => {
  it("transcodes, uploads and records the renditions and thumbnail", async () => {
    const { service, storage, repository } = setup();

    await expect(service.process(JOB)).resolves.toBe("processed");

    expect(repository.start).toHaveBeenCalledWith("user-1", CONTENT, JOB.key);
    expect(storage.upload.mock.calls.map((call) => call[1])).toEqual([
      `${PREFIX}720p.mp4`,
      `${PREFIX}480p.mp4`,
      `${PREFIX}thumb.jpg`,
    ]);
    expect(repository.complete).toHaveBeenCalledWith("user-1", CONTENT, {
      renditions: [
        { quality: "720p", key: `${PREFIX}720p.mp4`, width: 1280, height: 720 },
        { quality: "480p", key: `${PREFIX}480p.mp4`, width: 854, height: 480 },
      ],
      thumbnailKey: `${PREFIX}thumb.jpg`,
    });
  });

  it("only generates qualities up to the original", async () => {
    const { service, repository } = setup({ transcoder: fakeTranscoder({ ...HD, width: 854, height: 480 }) });

    await service.process(JOB);

    const result = repository.complete.mock.calls[0]![2];
    expect(result.renditions.map((r) => r.quality)).toEqual(["480p"]);
  });

  it("skips a video that was already processed", async () => {
    const { service, storage, repository } = setup({ repository: fakeRepository({ status: "done" }) });

    await expect(service.process(JOB)).resolves.toBe("already-done");
    expect(storage.head).not.toHaveBeenCalled();
    expect(repository.start).not.toHaveBeenCalled();
  });

  it("skips when another worker already finished the same message", async () => {
    const repository = fakeRepository();
    repository.start.mockResolvedValue(false);
    const { service, storage } = setup({ repository });

    await expect(service.process(JOB)).resolves.toBe("already-done");
    expect(storage.download).not.toHaveBeenCalled();
  });

  it("ignores files that are not videos", async () => {
    const { service, repository } = setup({ storage: fakeStorage("image/png") });

    await expect(service.process(JOB)).resolves.toBe("not-a-video");
    expect(repository.start).not.toHaveBeenCalled();
  });

  it("ends quietly when the source was deleted before processing", async () => {
    const storage = fakeStorage();
    storage.head.mockRejectedValue(Object.assign(new Error("x"), { name: "NotFound" }));
    const { service } = setup({ storage });

    await expect(service.process(JOB)).resolves.toBe("source-missing");
  });

  it("records a permanent failure for files without a video stream", async () => {
    const transcoder = fakeTranscoder();
    transcoder.probe.mockRejectedValue(Object.assign(new Error("sem vídeo"), { name: "NotAVideoError" }));
    const { service, repository } = setup({ transcoder });

    await expect(service.process(JOB)).resolves.toBe("invalid-video");
    expect(repository.fail).toHaveBeenCalledWith("user-1", CONTENT, "sem vídeo");
  });

  it("records the failure and rethrows transient errors so the queue retries", async () => {
    const transcoder = fakeTranscoder();
    transcoder.rendition.mockRejectedValue(Object.assign(new Error("ffmpeg código 1"), { name: "TranscodeError" }));
    const { service, repository } = setup({ transcoder });

    await expect(service.process(JOB)).rejects.toMatchObject({ name: "TranscodeError" });
    expect(repository.fail).toHaveBeenCalledWith("user-1", CONTENT, "ffmpeg código 1");
    expect(repository.complete).not.toHaveBeenCalled();
  });

  it("keeps the renditions when only the thumbnail fails", async () => {
    const transcoder = fakeTranscoder();
    transcoder.thumbnail.mockRejectedValue(new Error("thumb"));
    const { service, repository } = setup({ transcoder });

    await expect(service.process(JOB)).resolves.toBe("processed");
    expect(repository.complete.mock.calls[0]![2].thumbnailKey).toBeNull();
  });

  it("always removes the temporary files", async () => {
    const transcoder = fakeTranscoder();
    transcoder.rendition.mockRejectedValue(new Error("falha"));
    const { service } = setup({ transcoder });

    await service.process(JOB).catch(() => {});
    await setup().service.process(JOB);

    expect(existsSync(workDir) ? readdirSync(workDir) : []).toEqual([]);
  });

  it("removes the processed files and the state of a deleted video", async () => {
    const { service, storage, repository } = setup();

    await service.remove("user-1", CONTENT);

    expect(storage.deletePrefix).toHaveBeenCalledWith(PREFIX);
    expect(repository.delete).toHaveBeenCalledWith("user-1", CONTENT);
  });
});
