import { describe, expect, it, vi } from "vitest";
import type { VideoProcessingRecord } from "../src/models/video-processing.model";
import type { VideoProcessingRepository } from "../src/repositories/video-processing.repository";
import type { VideoStorage } from "../src/lib/aws/video-storage";
import { createVideoLibrary } from "../src/services/video-library.service";

const CONTENT = "0f8fad5b-d9cb-469f-a165-70867728950e";
const PREFIX = `processed/user-1/${CONTENT}/`;

function record(overrides: Partial<VideoProcessingRecord> = {}): VideoProcessingRecord {
  return {
    userId: "user-1",
    contentId: CONTENT,
    sourceKey: `uploads/user-1/${CONTENT}__a.mp4`,
    status: "done",
    attempts: 1,
    error: null,
    renditions: [
      { quality: "720p", key: `${PREFIX}720p.mp4`, width: 1280, height: 720 },
      { quality: "480p", key: `${PREFIX}480p.mp4`, width: 854, height: 480 },
    ],
    thumbnailKey: `${PREFIX}thumb.jpg`,
    updatedAt: "2026-12-08T10:00:00.000Z",
    ...overrides,
  };
}

function setup(found: VideoProcessingRecord | null) {
  const storage = {
    head: vi.fn(),
    download: vi.fn(),
    upload: vi.fn(),
    deletePrefix: vi.fn(async () => {}),
    signedUrl: vi.fn(async (key: string) => `https://signed/${key}`),
  } satisfies VideoStorage;
  const repository = {
    find: vi.fn(async () => found),
    start: vi.fn(),
    complete: vi.fn(),
    fail: vi.fn(),
    delete: vi.fn(async () => {}),
  } satisfies VideoProcessingRepository;
  return { library: createVideoLibrary({ storage, repository }), storage, repository };
}

describe("video library", () => {
  it("describes a processed video with signed links", async () => {
    const { library, storage } = setup(record());

    await expect(library.describe("user-1", CONTENT)).resolves.toEqual({
      status: "done",
      renditions: [
        { quality: "720p", width: 1280, height: 720, url: `https://signed/${PREFIX}720p.mp4` },
        { quality: "480p", width: 854, height: 480, url: `https://signed/${PREFIX}480p.mp4` },
      ],
      thumbnailUrl: `https://signed/${PREFIX}thumb.jpg`,
    });
    expect(storage.signedUrl).toHaveBeenCalledWith(`${PREFIX}720p.mp4`, 3600);
  });

  it("reports pending when no worker has picked the video yet", async () => {
    const { library, storage } = setup(null);

    await expect(library.describe("user-1", CONTENT)).resolves.toEqual({ status: "pending", renditions: [], thumbnailUrl: null });
    expect(storage.signedUrl).not.toHaveBeenCalled();
  });

  it.each(["processing", "failed"] as const)("reports %s without links", async (status) => {
    const { library } = setup(record({ status }));

    await expect(library.describe("user-1", CONTENT)).resolves.toEqual({ status, renditions: [], thumbnailUrl: null });
  });

  it("never signs keys outside the video folder", async () => {
    const { library, storage } = setup(record({
      renditions: [
        { quality: "720p", key: `${PREFIX}720p.mp4`, width: 1280, height: 720 },
        { quality: "480p", key: `uploads/user-2/x__secreto.mp4`, width: 854, height: 480 },
      ],
      thumbnailKey: `${PREFIX}../../user-2/thumb.jpg`,
    }));

    const result = await library.describe("user-1", CONTENT);

    expect(result.renditions.map((r) => r.quality)).toEqual(["720p"]);
    expect(result.thumbnailUrl).toBeNull();
    expect(storage.signedUrl).toHaveBeenCalledTimes(1);
  });

  it("removes the processed files and the state of a deleted video", async () => {
    const { library, storage, repository } = setup(record());

    await library.remove("user-1", CONTENT);

    expect(storage.deletePrefix).toHaveBeenCalledWith(PREFIX);
    expect(repository.delete).toHaveBeenCalledWith("user-1", CONTENT);
  });
});
