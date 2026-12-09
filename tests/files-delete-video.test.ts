import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  getAuthenticatedUser: vi.fn(),
  deleteFile: vi.fn(),
  deleteMetadata: vi.fn(),
  removeVideo: vi.fn(),
}));

vi.mock("@/lib/auth/session", () => ({ getAuthenticatedUser: mocks.getAuthenticatedUser }));
vi.mock("@/lib/aws/s3", () => ({ deleteFile: mocks.deleteFile, listFiles: vi.fn(), assertFileExists: vi.fn() }));
vi.mock("@/repositories/postgres-file-metadata.repository", () => ({
  postgresFileMetadataRepository: { delete: mocks.deleteMetadata },
}));
vi.mock("@/lib/video/app-library", () => ({ getVideoLibrary: () => ({ remove: mocks.removeVideo }) }));

import { DELETE } from "../src/app/api/files/route";

const CONTENT = "0f8fad5b-d9cb-469f-a165-70867728950e";
const remove = (key: string) =>
  DELETE(new Request(`http://localhost/api/files?key=${encodeURIComponent(key)}`, { method: "DELETE" }));

beforeEach(() => {
  vi.clearAllMocks();
  vi.stubEnv("DATABASE_URL", "postgresql://u:p@db/tes");
  mocks.getAuthenticatedUser.mockResolvedValue({ userId: "user-1" });
  mocks.deleteFile.mockResolvedValue(undefined);
  mocks.deleteMetadata.mockResolvedValue(undefined);
  mocks.removeVideo.mockResolvedValue(undefined);
});

afterEach(() => vi.unstubAllEnvs());

describe("DELETE /api/files with processed videos", () => {
  it("removes the processed versions of a deleted video", async () => {
    const response = await remove(`uploads/user-1/${CONTENT}__ferias.mp4`);

    expect(response.status).toBe(200);
    expect(mocks.deleteFile).toHaveBeenCalledWith("user-1", `uploads/user-1/${CONTENT}__ferias.mp4`);
    expect(mocks.removeVideo).toHaveBeenCalledWith("user-1", CONTENT);
  });

  it("keeps deleting files that were never processed", async () => {
    const response = await remove("uploads/user-1/antigo.pdf");

    expect(response.status).toBe(200);
    expect(mocks.removeVideo).not.toHaveBeenCalled();
  });

  it("does not undo the deletion when the cleanup fails", async () => {
    mocks.removeVideo.mockRejectedValue(new Error("S3 indisponível"));
    const error = vi.spyOn(console, "error").mockImplementation(() => {});

    const response = await remove(`uploads/user-1/${CONTENT}__ferias.mp4`);

    expect(response.status).toBe(200);
    expect(error).toHaveBeenCalledWith("remove processed video failed", expect.any(Error));
    error.mockRestore();
  });

  it("does not touch processed videos when the original deletion is refused", async () => {
    mocks.deleteFile.mockRejectedValue(Object.assign(new Error("FORBIDDEN"), { name: "ForbiddenError" }));

    const response = await remove(`uploads/user-2/${CONTENT}__a.mp4`);

    expect(response.status).toBe(403);
    expect(mocks.removeVideo).not.toHaveBeenCalled();
  });
});
