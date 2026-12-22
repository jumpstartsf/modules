import Fastify from "fastify";
import { db } from "./db.ts";

const note = {
  type: "object",
  required: ["text"],
  properties: { text: { type: "string", minLength: 1 } },
} as const;

export function build() {
  const app = Fastify({ logger: process.env.NODE_TEST_CONTEXT === undefined });

  // The load balancer's check. It doesn't touch the database, so a database
  // problem doesn't make AWS replace every running copy of the service.
  app.get("/healthz", async () => ({ status: "ok" }));

  app.get("/notes", async () => {
    const { rows } = await db.query(
      "SELECT id::int, text, created_at FROM notes ORDER BY id",
    );
    return rows;
  });

  app.post<{ Body: { text: string } }>(
    "/notes",
    { schema: { body: note } },
    async (request, reply) => {
      const { rows } = await db.query(
        "INSERT INTO notes (text) VALUES ($1) RETURNING id::int, text, created_at",
        [request.body.text],
      );
      return reply.code(201).send(rows[0]);
    },
  );

  return app;
}
