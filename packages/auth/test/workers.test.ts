// An app on Cloudflare Workers, as a client makes one: the package as npm has
// it, bundled and run by Wrangler, with Hono, D1 and Cloudflare's email
// binding. It runs on Cloudflare's own runtime (workerd), on this machine.
import assert from "node:assert/strict";
import { execFile, spawn, type ChildProcess } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, it } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const run = promisify(execFile);
const root = fileURLToPath(new URL("..", import.meta.url));
const wrangler = join(root, "node_modules/wrangler/bin/wrangler.js");
const env = { ...process.env, CI: "1", NO_COLOR: "1", WRANGLER_SEND_METRICS: "false" };
const dir = mkdtempSync(join(tmpdir(), "auth-worker-"));
let dev: ChildProcess;
let origin: string;
let log = "";

before(async () => {
  await run("npm", ["run", "build"], { cwd: root });
  const installed = join(dir, "node_modules/@jumpstartsf/auth");
  for (const d of [installed, join(dir, "migrations"), join(dir, "src")]) mkdirSync(d, { recursive: true });
  cpSync(join(root, "dist"), join(installed, "dist"), { recursive: true });
  cpSync(join(root, "package.json"), join(installed, "package.json"));
  cpSync(join(root, "node_modules/hono"), join(dir, "node_modules/hono"), { recursive: true });
  cpSync(join(root, "dist/sql/auth_1.sql"), join(dir, "migrations/0001_auth.sql"));

  const free = createServer().listen(0, "127.0.0.1");
  await new Promise((done) => free.once("listening", done));
  const { port } = free.address() as AddressInfo;
  await new Promise((done) => free.close(done));
  origin = `http://localhost:${port}`;

  writeFileSync(join(dir, "wrangler.json"), JSON.stringify({
    name: "app", main: "src/index.ts", compatibility_date: "2026-12-01",
    d1_databases: [{ binding: "DB", database_name: "app", database_id: "local" }], send_email: [{ name: "EMAIL" }],
  }));
  writeFileSync(join(dir, "src/index.ts"), `
    import { cloudflareEmail, createAuth, d1 } from "@jumpstartsf/auth";
    import { Hono } from "hono";
    const auth = (env) => createAuth({
      app: "Acme", url: "${origin}", database: d1(env.DB), google: { clientId: "x", clientSecret: "x" },
      sendEmail: cloudflareEmail(env.EMAIL, { email: "login@app.test", name: "Acme" }),
    });
    const app = new Hono();
    app.all("/auth/*", (c) => auth(c.env).handler(c.req.raw));
    app.get("/me", async (c) => c.json(await auth(c.env).session(c.req.raw)));
    app.get("/migrate", async (c) => c.json(await auth(c.env).migrate() ?? "done"));
    export default app;`);
  await run(process.execPath, [wrangler, "d1", "migrations", "apply", "app", "--local"], { cwd: dir, env });

  dev = spawn(process.execPath, [wrangler, "dev", "--port", String(port)], { cwd: dir, env });
  for (const out of [dev.stdout!, dev.stderr!]) out.on("data", (d) => { log += d; });
  for (let i = 0; !(await fetch(`${origin}/me`).then((r) => r.ok, () => false)); i++) {
    if (i > 150 || dev.exitCode !== null) throw new Error(`wrangler didn't start:\n${log}`);
    await new Promise((done) => setTimeout(done, 200));
  }
}, { timeout: 60_000 });
after(async () => {
  if (dev?.exitCode === null) {
    const ended = new Promise((done) => dev.once("exit", done));
    dev.kill();
    await ended;
  }
  rmSync(dir, { recursive: true, force: true });
});

function browser() {
  const jar = new Map<string, string>();
  const call = async (method: string, path: string, body?: unknown) => {
    const res = await fetch(origin + path, { method, redirect: "manual", headers: { cookie: [...jar].map((c) => c.join("=")).join("; "), ...(method === "POST" ? { origin } : {}) }, ...(body ? { body: JSON.stringify(body) } : {}) });
    for (const c of res.headers.getSetCookie()) { const [, k, v] = /^([^=]+)=([^;]*)/.exec(c)!; jar.set(k!, v!); }
    const text = await res.text();
    return { status: res.status, text, body: text.startsWith("{") ? JSON.parse(text) : null, to: res.headers.get("location") };
  };
  return {
    get: (path: string) => call("GET", path), post: (path: string, body: unknown = {}) => call("POST", path, body),
    async signIn(email: string) {
      assert.equal((await call("POST", "/auth/email", { email })).status, 200);
      // Wrangler doesn't send the email: it says in which file it is.
      const file = new RegExp(`To: ${email}\\s+Subject: Your Acme sign-in code\\s+Text: (\\S+)`);
      for (let i = 0; i < 50 && !file.test(log); i++) await new Promise((done) => setTimeout(done, 100));
      return call("POST", "/auth/email/verify", { code: /code is (\S+)/.exec(readFileSync(file.exec(log)![1]!, "utf8"))![1] });
    },
  };
}

it("signs in, invites, changes roles and removes, on Workers with D1", async () => {
  assert.equal((await browser().get("/migrate")).text, `"done"`); // the SQL file did it all
  const [lee, ana] = [browser(), browser()];
  assert.match((await lee.get("/auth/login")).text, /Continue with Google/);
  assert.match((await lee.get("/auth/google")).to!, /^https:\/\/accounts\.google\.com\/.*code_challenge=/);
  assert.equal((await lee.signIn("lee@acme.test")).status, 200);
  assert.equal((await lee.post("/auth/companies", { name: "Acme Inc" })).status, 201);
  assert.equal((await lee.post("/auth/invites", { email: "ana@acme.test", role: "admin" })).status, 201);
  assert.match((await ana.signIn("ana@acme.test")).body.next, /^\/auth\/invitations/);
  const [{ company }] = (await ana.get("/auth/session")).body.invitations;
  assert.equal((await ana.post("/auth/invitations/accept", { id: company.id })).status, 200);
  const me = (await ana.get("/me")).body;
  assert.deepEqual([me.user.email, me.company.name, me.company.role], ["ana@acme.test", "Acme Inc", "admin"]);

  // A demoted admin who keeps asking to be one again.
  const id = me.user.id;
  const [demoted] = await Promise.all([lee.post("/auth/people/role", { id, role: "member" }), ...[1, 2, 3, 4].map(() => ana.post("/auth/people/role", { id, role: "admin" }))]);
  assert.equal(demoted!.status, 200);
  assert.equal((await ana.get("/me")).body.company.role, "member");
  assert.equal((await lee.post("/auth/people/remove", { id })).status, 200);
  assert.equal((await ana.get("/me")).text, "null");
});
