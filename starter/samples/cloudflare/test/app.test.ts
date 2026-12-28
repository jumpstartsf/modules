import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { createTestHarness } from "wrangler";

// The real app on Cloudflare's own runtime, with an empty database.
const server = createTestHarness({
  workers: [{ configPath: "./wrangler.jsonc" }],
});

before(async () => {
  await server.listen();
  await server.getWorker().applyD1Migrations("DB");
});
after(() => server.close());

const save = (body: string) =>
  server.fetch("/notes", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body,
  });

test("the health check passes", async () => {
  assert.equal((await server.fetch("/healthz")).status, 200);
});

test("the page is served", async () => {
  assert.match(await (await server.fetch("/")).text(), /<h1>/);
});

test("a note is saved and listed", async () => {
  assert.equal((await save('{"text":"hello"}')).status, 201);
  const notes = (await (await server.fetch("/notes")).json()) as {
    text: string;
  }[];
  assert.deepEqual(
    notes.map((n) => n.text),
    ["hello"],
  );
});

test("an empty note is refused", async () => {
  for (const body of ['{"text":""}', "null", "not json"]) {
    assert.equal((await save(body)).status, 400);
  }
});
