import { beforeEach, describe, expect, it, vi } from "vitest";

const query = vi.hoisted(() => vi.fn());
vi.mock("@/lib/db/postgres", () => ({
  getPostgresPool: () => ({ query }),
}));

import { postgresFileMetadataRepository } from "../src/repositories/postgres-file-metadata.repository";

beforeEach(() => vi.clearAllMocks());

describe("PostgreSQL file metadata repository", () => {
  it("scopes reads by user and content key", async () => {
    query.mockResolvedValue({ rows: [{ content_key: "uploads/u1/a.jpg", metadata: { image: { width: 10 } } }] });

    const result = await postgresFileMetadataRepository.findMany("u1", ["uploads/u1/a.jpg"]);

    expect(result.get("uploads/u1/a.jpg")).toEqual({ image: { width: 10 } });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("user_id = $1 AND content_key = ANY"),
      ["u1", ["uploads/u1/a.jpg"]],
    );
  });

  it("upserts JSON metadata without discarding fields already stored", async () => {
    query.mockResolvedValue({ rows: [] });

    await postgresFileMetadataRepository.save("u1", "uploads/u1/a.jpg", { description: "Foto" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("metadata = file_metadata.metadata || EXCLUDED.metadata"),
      ["u1", "uploads/u1/a.jpg", JSON.stringify({ description: "Foto" })],
    );
  });
});
