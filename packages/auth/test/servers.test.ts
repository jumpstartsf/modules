// The package on the servers people use, over real HTTP.
import assert from "node:assert/strict";
import { createServer, request, type Server } from "node:http";
import { connect, type AddressInfo } from "node:net";
import { after, describe, it } from "node:test";
import express from "express";
import Fastify from "fastify";
import type { Auth } from "../src/index.ts";
import { ORIGIN, app, sqlite } from "./support.ts";

const servers: Server[] = [];
after(() => servers.forEach((s) => s.close()));

const setups: Record<string, (auth: Auth) => Promise<Server>> = {
  "node:http": async (auth) => createServer((req, res) => void auth.node(req, res, async () => { res.end(JSON.stringify(await auth.session(req))); })),
  Express: async (auth) => {
    const e = express();
    e.use(auth.node);
    e.use(express.json());
    e.get("/me", async (req, res) => void res.json(await auth.session(req)));
    return createServer(e);
  },
  "Express, mounted at /auth": async (auth) => {
    const e = express();
    e.use("/auth", auth.node);
    e.get("/me", async (req, res) => void res.json(await auth.session(req)));
    return createServer(e);
  },
  Fastify: async (auth) => {
    const f = Fastify();
    f.addHook("onRequest", async (req, reply) => {
      if (!req.url.startsWith("/auth/")) return;
      reply.hijack();
      await auth.node(req.raw, reply.raw);
    });
    f.get("/me", async (req, reply) => reply.send(JSON.stringify(await auth.session(req))));
    await f.ready();
    return f.server;
  },
};

for (const [name, setup] of Object.entries(setups)) describe(name, () => {
  it("signs in, answers the app's own route, and survives a bad request", async () => {
    const { auth, lastCode } = app(sqlite());
    await auth.migrate();
    const server = await setup(auth);
    servers.push(server);
    await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
    const { port } = server.address() as AddressInfo;
    const call = (method: string, path: string, body = "", cookie = "") => new Promise<{ status: number; cookies: string[]; text: string }>((done, fail) => {
      const req = request({ port, host: "127.0.0.1", method, path, headers: { host: "evil.test", cookie, "content-type": "application/json", "content-length": Buffer.byteLength(body), ...(method === "POST" ? { origin: ORIGIN } : {}) } }, async (res) => {
        let text = "";
        for await (const c of res) text += c;
        done({ status: res.statusCode!, cookies: res.headers["set-cookie"] ?? [], text });
      });
      req.on("error", fail).end(body);
    });
    const jar = (cookies: string[]) => cookies.map((c) => c.split(";")[0]).join("; ");

    const asked = await call("POST", "/auth/email", JSON.stringify({ email: "lee@acme.test" }));
    assert.equal(asked.status, 200);
    const signedIn = await call("POST", "/auth/email/verify", JSON.stringify({ code: lastCode() }), jar(asked.cookies));
    assert.equal(signedIn.cookies.length, 2);
    assert.equal(JSON.parse((await call("GET", "/me", "", jar(signedIn.cookies))).text).user.email, "lee@acme.test");
    assert.equal((await call("GET", "/me")).text, "null");

    // A rule in front of the app sees the path as it was sent, so another spelling mustn't work.
    for (const path of ["/auth/./email", "/auth/x/../email", "/auth/x/%2e%2e/email", "/auth/x\\..\\email"]) assert.notEqual((await call("POST", path, JSON.stringify({ email: "x@acme.test" }))).status, 200, path);
    assert.equal((await call("POST", "/auth/email", "x".repeat(20_000)).catch(() => ({ status: 413 }))).status, 413);
    // A browser that hangs up halfway mustn't take the app down.
    await new Promise<void>((done) => {
      const socket = connect(port, "127.0.0.1", () => {
        socket.write("POST /auth/email HTTP/1.1\r\nHost: x\r\nContent-Length: 500\r\n\r\n{");
        setTimeout(() => { socket.destroy(); done(); }, 50);
      });
    });
    await new Promise((done) => setTimeout(done, 50));
    assert.equal((await call("GET", "/auth/session")).text, "null");
  });
});
