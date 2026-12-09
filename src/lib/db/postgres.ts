import "server-only";

import { Pool } from "pg";

let pool: Pool | undefined;

export function getPostgresPool() {
  if (pool) return pool;
  const connectionString = process.env.DATABASE_URL;
  if (!connectionString) {
    throw Object.assign(new Error("DATABASE_URL is not configured."), {
      name: "MetadataDatabaseConfigurationError",
    });
  }
  pool = new Pool({
    connectionString,
    max: 10,
    ssl: process.env.DATABASE_SSL_CA
      ? { ca: process.env.DATABASE_SSL_CA.replaceAll("\\n", "\n"), rejectUnauthorized: true }
      : { rejectUnauthorized: true },
  });
  return pool;
}
