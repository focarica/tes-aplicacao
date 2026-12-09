import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  getAuthenticatedUser: vi.fn(),
  assertFileExists: vi.fn(),
  describe: vi.fn(),
}));

vi.mock("@/lib/auth/session", () => ({ getAuthenticatedUser: mocks.getAuthenticatedUser }));
vi.mock("@/lib/aws/s3", () => ({ assertFileExists: mocks.assertFileExists }));
vi.mock("@/lib/video/app-library", () => ({ getVideoLibrary: () => ({ describe: mocks.describe }) }));

import { GET } from "../src/app/api/files/video/route";

const CONTENT = "0f8fad5b-d9cb-469f-a165-70867728950e";
const KEY = `uploads/user-1/${CONTENT}__ferias.mp4`;
const request = (key: string) => new Request(`http://localhost/api/files/video?key=${encodeURIComponent(key)}`);

beforeEach(() => {
  vi.clearAllMocks();
  vi.stubEnv("DATABASE_URL", "postgresql://u:p@db/tes");
  mocks.getAuthenticatedUser.mockResolvedValue({ userId: "user-1" });
  mocks.assertFileExists.mockResolvedValue(undefined);
  mocks.describe.mockResolvedValue({ status: "done", renditions: [], thumbnailUrl: null });
});

afterEach(() => vi.unstubAllEnvs());

describe("GET /api/files/video", () => {
  it("returns the processing state of the user's video", async () => {
    const response = await GET(request(KEY));

    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ status: "done", renditions: [], thumbnailUrl: null });
    expect(mocks.assertFileExists).toHaveBeenCalledWith("user-1", KEY);
    expect(mocks.describe).toHaveBeenCalledWith("user-1", CONTENT);
  });

  it("requires authentication", async () => {
    mocks.getAuthenticatedUser.mockResolvedValue(null);
    expect((await GET(request(KEY))).status).toBe(401);
  });

  it.each([
    ["a missing key", "http://localhost/api/files/video"],
    ["a key without UUID", `http://localhost/api/files/video?key=${encodeURIComponent("uploads/user-1/a.mp4")}`],
  ])("rejects %s", async (_label, url) => {
    expect((await GET(new Request(url))).status).toBe(400);
    expect(mocks.describe).not.toHaveBeenCalled();
  });

  it("refuses another user's video", async () => {
    const response = await GET(request(`uploads/user-2/${CONTENT}__a.mp4`));

    expect(response.status).toBe(403);
    expect(mocks.describe).not.toHaveBeenCalled();
  });

  it("answers 404 when the original no longer exists", async () => {
    mocks.assertFileExists.mockRejectedValue(Object.assign(new Error("x"), { name: "NotFound" }));
    expect((await GET(request(KEY))).status).toBe(404);
  });

  it("answers 503 without the metadata database", async () => {
    vi.stubEnv("DATABASE_URL", "");
    expect((await GET(request(KEY))).status).toBe(503);
  });
});
