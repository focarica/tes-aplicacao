import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  getAuthenticatedUser: vi.fn(),
  assertFileExists: vi.fn(),
  find: vi.fn(),
  save: vi.fn(),
}));

vi.mock("@/lib/auth/session", () => ({ getAuthenticatedUser: mocks.getAuthenticatedUser }));
vi.mock("@/lib/aws/s3", () => ({ assertFileExists: mocks.assertFileExists }));
vi.mock("@/repositories/postgres-file-metadata.repository", () => ({
  postgresFileMetadataRepository: { find: mocks.find, save: mocks.save },
}));

import { GET, PUT } from "../src/app/api/files/metadata/route";

beforeEach(() => {
  vi.clearAllMocks();
  mocks.getAuthenticatedUser.mockResolvedValue({ userId: "user-1" });
  mocks.assertFileExists.mockResolvedValue(undefined);
  mocks.find.mockResolvedValue({ audio: { channels: 2 } });
  mocks.save.mockResolvedValue(undefined);
});

describe("/api/files/metadata", () => {
  it("requires authentication", async () => {
    mocks.getAuthenticatedUser.mockResolvedValue(null);

    const response = await GET(new Request("http://localhost/api/files/metadata?key=uploads/user-1/file.mp3"));

    expect(response.status).toBe(401);
    expect(mocks.find).not.toHaveBeenCalled();
  });

  it("returns metadata for the requested key", async () => {
    const response = await GET(new Request("http://localhost/api/files/metadata?key=uploads/user-1/file.mp3"));

    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ metadata: { audio: { channels: 2 } } });
    expect(mocks.find).toHaveBeenCalledWith("user-1", "uploads/user-1/file.mp3");
  });

  it("validates and saves metadata", async () => {
    const response = await PUT(new Request("http://localhost/api/files/metadata?key=uploads/user-1/file.mp3", {
      method: "PUT",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ audio: { channels: 2, sampleRate: 44100 }, genre: "jazz" }),
    }));

    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ ok: true });
    expect(mocks.save).toHaveBeenCalledWith("user-1", "uploads/user-1/file.mp3", {
      audio: { channels: 2, sampleRate: 44100 },
      genre: "jazz",
    });
  });

  it("rejects invalid metadata before saving", async () => {
    const response = await PUT(new Request("http://localhost/api/files/metadata?key=uploads/user-1/file.mp3", {
      method: "PUT",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ audio: { channels: -1 } }),
    }));

    expect(response.status).toBe(400);
    expect(mocks.save).not.toHaveBeenCalled();
  });
});
