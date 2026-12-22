import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { build } from "../src/app.ts";
import { db, migrate } from "../src/db.ts";

const app = build();

before(async () => {
  await migrate();
  await db.query("TRUNCATE notes");
});
after(async () => {
  await app.close();
  await db.end();
});

test("the health check passes", async () => {
  assert.equal((await app.inject("/healthz")).statusCode, 200);
});

test("a note is saved and listed", async () => {
  const saved = await app.inject({
    method: "POST",
    url: "/notes",
    payload: { text: "hello" },
  });
  assert.equal(saved.statusCode, 201);
  const notes = (await app.inject("/notes")).json<{ text: string }[]>();
  assert.deepEqual(
    notes.map((n) => n.text),
    ["hello"],
  );
});

test("an empty note is refused", async () => {
  const response = await app.inject({
    method: "POST",
    url: "/notes",
    payload: { text: "" },
  });
  assert.equal(response.statusCode, 400);
});
