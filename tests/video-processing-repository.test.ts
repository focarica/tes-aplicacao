import { beforeEach, describe, expect, it, vi } from "vitest";

const query = vi.hoisted(() => vi.fn());
vi.mock("@/lib/db/postgres", () => ({
  getPostgresPool: () => ({ query }),
}));

import { postgresVideoProcessingRepository as repository } from "../src/repositories/postgres-video-processing.repository";
import { parseUploadKey, processedPrefix } from "../src/lib/video/keys";

const USER = "user-1";
const CONTENT = "0f8fad5b-d9cb-469f-a165-70867728950e";

beforeEach(() => vi.clearAllMocks());

describe("upload keys", () => {
  it("extracts the owner and the content UUID", () => {
    expect(parseUploadKey(`uploads/${USER}/${CONTENT}__ferias.mp4`)).toEqual({ userId: USER, contentId: CONTENT });
    expect(parseUploadKey(`uploads/${USER}/${CONTENT.toUpperCase()}__a.mp4`)?.contentId).toBe(CONTENT);
  });

  it.each([
    ["an avatar", `avatars/${USER}/${CONTENT}__foto.png`],
    ["a processed file", `processed/${USER}/${CONTENT}/720p.mp4`],
    ["a key without UUID", `uploads/${USER}/video.mp4`],
    ["a nested key", `uploads/${USER}/x/${CONTENT}__a.mp4`],
    ["a traversal", `uploads/${USER}/../${CONTENT}__a.mp4`],
  ])("rejects %s", (_label, key) => {
    expect(parseUploadKey(key)).toBeNull();
  });

  it("builds the folder of the processed files", () => {
    expect(processedPrefix(USER, CONTENT)).toBe(`processed/${USER}/${CONTENT}/`);
  });
});

describe("PostgreSQL video processing repository", () => {
  it("maps a stored row", async () => {
    query.mockResolvedValue({
      rows: [{
        user_id: USER,
        content_id: CONTENT,
        source_key: "uploads/k",
        status: "done",
        attempts: 1,
        error: null,
        renditions: [{ quality: "720p", key: "processed/k/720p.mp4", width: 1280, height: 720 }],
        thumbnail_key: "processed/k/thumb.jpg",
        updated_at: new Date("2026-12-08T10:00:00Z"),
      }],
    });

    await expect(repository.find(USER, CONTENT)).resolves.toMatchObject({
      status: "done",
      renditions: [{ quality: "720p" }],
      thumbnailKey: "processed/k/thumb.jpg",
      updatedAt: "2026-12-08T10:00:00.000Z",
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("WHERE user_id = $1 AND content_id = $2"), [USER, CONTENT]);
  });

  it("returns null when the video was never processed", async () => {
    query.mockResolvedValue({ rows: [] });
    await expect(repository.find(USER, CONTENT)).resolves.toBeNull();
  });

  it("starts processing without reopening a finished video", async () => {
    query.mockResolvedValueOnce({ rows: [{ status: "processing" }] });
    await expect(repository.start(USER, CONTENT, "uploads/k")).resolves.toBe(true);
    expect(query).toHaveBeenCalledWith(expect.stringContaining("WHERE video_processing.status <> 'done'"), [USER, CONTENT, "uploads/k"]);

    query.mockResolvedValueOnce({ rows: [] });
    await expect(repository.start(USER, CONTENT, "uploads/k")).resolves.toBe(false);
  });

  it("stores the renditions as JSON when the processing finishes", async () => {
    query.mockResolvedValue({ rows: [] });
    const renditions = [{ quality: "480p", key: "processed/k/480p.mp4", width: 854, height: 480 }];

    await repository.complete(USER, CONTENT, { renditions, thumbnailKey: null });

    expect(query).toHaveBeenCalledWith(expect.stringContaining("status = 'done'"), [USER, CONTENT, JSON.stringify(renditions), null]);
  });

  it("truncates long error messages", async () => {
    query.mockResolvedValue({ rows: [] });

    await repository.fail(USER, CONTENT, "x".repeat(5000));

    const params = query.mock.calls[0][1] as string[];
    expect(params[2]).toHaveLength(1000);
  });

  it("deletes the state of a video", async () => {
    query.mockResolvedValue({ rows: [] });
    await repository.delete(USER, CONTENT);
    expect(query).toHaveBeenCalledWith(expect.stringContaining("DELETE FROM video_processing"), [USER, CONTENT]);
  });
});
