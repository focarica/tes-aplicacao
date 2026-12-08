import { beforeEach, describe, expect, it, vi } from "vitest";

const query = vi.hoisted(() => vi.fn());
vi.mock("@/lib/db/postgres", () => ({
  getPostgresPool: () => ({ query }),
}));

import { postgresFileMetadataRepository } from "../src/repositories/postgres-file-metadata.repository";

beforeEach(() => vi.clearAllMocks());

describe("PostgreSQL file metadata repository", () => {
  it("scopes reads by user and content key", async () => {
    query.mockResolvedValue({
      rows: [{
        content_key: "uploads/u1/a.jpg",
        filename: null,
        description: null,
        tags: null,
        metadata: { image: { width: 10 } },
      }],
    });

    const result = await postgresFileMetadataRepository.findMany("u1", ["uploads/u1/a.jpg"]);

    expect(result.get("uploads/u1/a.jpg")).toEqual({ image: { width: 10 } });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("user_id = $1 AND content_key = ANY"),
      ["u1", ["uploads/u1/a.jpg"]],
    );
  });

  it("merges editable columns with the stored JSON metadata", async () => {
    query.mockResolvedValue({
      rows: [{
        content_key: "uploads/u1/a.jpg",
        filename: "Foto.jpg",
        description: "Praia",
        tags: ["verão"],
        metadata: { image: { width: 10 } },
      }],
    });

    const result = await postgresFileMetadataRepository.find("u1", "uploads/u1/a.jpg");

    expect(result).toEqual({
      filename: "Foto.jpg",
      description: "Praia",
      tags: ["verão"],
      image: { width: 10 },
    });
  });

  it("saves editable fields in columns and technical metadata as JSON", async () => {
    query.mockResolvedValue({ rows: [] });

    await postgresFileMetadataRepository.save("u1", "uploads/u1/a.jpg", {
      filename: "Foto.jpg",
      description: "Praia",
      tags: ["verão"],
      audio: { channels: 2 },
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("filename, description, tags, metadata"),
      ["u1", "uploads/u1/a.jpg", "Foto.jpg", "Praia", ["verão"], JSON.stringify({ audio: { channels: 2 } })],
    );
  });
});
