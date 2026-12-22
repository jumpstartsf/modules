import { readdir, readFile } from "node:fs/promises";
import pg from "pg";

const { DB_HOST, DB_PORT, DB_NAME, DB_USER } = process.env;
const password = process.env.DB_PASSWORD;

// Encryption follows PGSSLMODE: off in .env.example, checked in the Dockerfile.
export const db = new pg.Pool({
  host: DB_HOST,
  port: Number(DB_PORT ?? 5432),
  database: DB_NAME,
  user: DB_USER,
  password,
});

const folder = new URL("../migrations/", import.meta.url);

// Runs each new file in migrations/, in name order, once. The lock makes
// tasks that start together wait for each other.
export async function migrate(): Promise<void> {
  const client = await db.connect();
  try {
    await client.query("BEGIN");
    await client.query("SELECT pg_advisory_xact_lock(1)");
    await client.query(
      "CREATE TABLE IF NOT EXISTS migrations (name text PRIMARY KEY)",
    );
    const { rows } = await client.query<{ name: string }>(
      "SELECT name FROM migrations",
    );
    const done = new Set(rows.map((row) => row.name));
    for (const name of (await readdir(folder)).sort()) {
      if (done.has(name)) continue;
      await client.query(await readFile(new URL(name, folder), "utf8"));
      await client.query("INSERT INTO migrations (name) VALUES ($1)", [name]);
    }
    await client.query("COMMIT");
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  } finally {
    client.release();
  }
}
