import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";

// What wrangler.jsonc gives this app.
export type Env = { DB: D1Database; ENVIRONMENT: string };

type Note = { id: number; text: string; created_at: string };

const app = new Hono<{ Bindings: Env }>();

// The deploy's check, and the one address of an internal app that needs no
// sign-in. It doesn't touch the database.
app.get("/healthz", (c) => c.json({ status: "ok" }));

// Always read with a LIMIT: Cloudflare counts every row a query reads.
app.get("/notes", async (c) => {
  const { results } = await c.env.DB.prepare(
    "SELECT id, text, created_at FROM notes ORDER BY id DESC LIMIT 100",
  ).all<Note>();
  return c.json(results);
});

app.post("/notes", bodyLimit({ maxSize: 10_000 }), async (c) => {
  const body: unknown = await c.req.json().catch(() => null);
  const text =
    body && typeof body === "object" && "text" in body ? body.text : null;
  if (typeof text !== "string" || text === "") {
    return c.json({ error: "text is required" }, 400);
  }
  const note = await c.env.DB.prepare(
    "INSERT INTO notes (text) VALUES (?) RETURNING id, text, created_at",
  )
    .bind(text)
    .first<Note>();
  return c.json(note, 201);
});

export default app;
