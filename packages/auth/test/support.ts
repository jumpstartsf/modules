// The same app on both databases it supports, a browser that keeps cookies,
// and a Google that signs real tokens. Nothing here reaches the network.
import { DatabaseSync, type SQLInputValue } from "node:sqlite";
import pg from "pg";
import { sha256, toB64url } from "../src/crypto.ts";
import { createAuth, d1, postgres, type AuthConfig, type Database, type Email } from "../src/index.ts";

export const ORIGIN = "https://app.test";

/** D1 on Node's own SQLite, the same engine. */
export function sqlite(): Database {
  const file = new DatabaseSync(":memory:");
  const statement = (sql: string, args: SQLInputValue[] = []) => {
    const now = () => ({ results: file.prepare(sql).all(...args) as unknown[] });
    return { bind: (...a: unknown[]) => statement(sql, a as SQLInputValue[]), all: async () => now(), now };
  };
  type Now = ReturnType<typeof statement>;
  return d1({
    prepare: (sql) => statement(sql),
    batch: async (list) => {
      file.exec("BEGIN");
      try {
        const out = (list as Now[]).map((s) => s.now()); // D1 runs a batch without anything in between
        file.exec("COMMIT");
        return out;
      } catch (e) {
        file.exec("ROLLBACK");
        throw e;
      }
    },
  });
}

const url = process.env.AUTH_TEST_DATABASE_URL;
if (!url && process.env.CI) throw new Error("Set AUTH_TEST_DATABASE_URL: CI tests on a real Postgres");
export const pool = url ? new pg.Pool({ connectionString: url, max: 10 }) : null;
/** Postgres, emptied. */
export async function freshPostgres() {
  await pool!.query("DROP SCHEMA public CASCADE");
  await pool!.query("CREATE SCHEMA public");
  return postgres(pool!);
}

export function app(database: Database, more: Partial<AuthConfig> = {}) {
  const sent: Email[] = [];
  const auth = createAuth({
    app: "Acme", url: ORIGIN, database, google: { clientId: "client", clientSecret: "secret" },
    sendEmail: async (e) => void sent.push(e), ...more,
  });
  const lastCode = () => /Your code is (\S+)/.exec(sent.at(-1)!.text)![1]!;

  function browser() {
    const jar = new Map<string, string>();
    const cookie = () => [...jar].map(([k, v]) => `${k}=${v}`).join("; ");
    async function call(method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
      const res = await auth.handler(new Request(ORIGIN + path, {
        method, headers: { cookie: cookie(), ...(method === "POST" ? { origin: ORIGIN, "sec-fetch-site": "same-origin" } : {}), ...headers },
        ...(method === "POST" ? { body: typeof body === "string" ? body : JSON.stringify(body ?? {}) } : {}),
      }));
      for (const c of res.headers.getSetCookie()) {
        const [, name, value] = /^([^=]+)=([^;]*)/.exec(c)!;
        if (/Max-Age=0/.test(c)) jar.delete(name!);
        else jar.set(name!, value!);
      }
      const text = await res.text();
      return { status: res.status, headers: res.headers, to: res.headers.get("location"), text, body: res.headers.get("content-type")?.includes("json") ? JSON.parse(text) : null };
    }
    return {
      jar, cookie,
      get: (path: string, headers?: Record<string, string>) => call("GET", path, undefined, headers),
      post: (path: string, body?: unknown, headers?: Record<string, string>) => call("POST", path, body, headers),
      session: async () => (await call("GET", "/auth/session")).body,
      async withCode(email: string) {
        await call("POST", "/auth/email", { email });
        return call("POST", "/auth/email/verify", { code: lastCode() });
      },
      /** The whole trip to Google and back, for a Google account with these claims. */
      async withGoogle(claims: Record<string, unknown>, path = "/auth/google") {
        const { to } = await call("GET", path);
        return call("GET", await google.approve(to!, claims));
      },
    };
  }
  return { auth, sent, lastCode, browser };
}
export type Browser = ReturnType<ReturnType<typeof app>["browser"]>;

const rsa = { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]) };
const pair = () => crypto.subtle.generateKey(rsa, true, ["sign", "verify"]) as Promise<CryptoKeyPair>;
const [real, fake] = await Promise.all([pair(), pair()]);
const b64 = (v: unknown) => toB64url(new TextEncoder().encode(typeof v === "string" ? v : JSON.stringify(v)));
const jwt = async (claims: unknown, key: CryptoKey, head: object) => {
  const body = `${b64(head)}.${b64(claims)}`;
  return `${body}.${toB64url(new Uint8Array(await crypto.subtle.sign(rsa.name, key, new TextEncoder().encode(body))))}`;
};

/** Google's side. It gives a token once per code, to whoever holds the PKCE verifier. */
export const google = {
  codes: new Map<string, { token: string; challenge: string }>(),
  async approve(to: string, claims: Record<string, unknown>, how: "real" | "fake" | "none" = "real") {
    const asked = new URL(to).searchParams;
    const all = { iss: "https://accounts.google.com", aud: "client", exp: Date.now() / 1000 + 60, nonce: asked.get("nonce"), email_verified: true, ...claims };
    const token = how === "none" ? `${b64({ alg: "none", kid: "k" })}.${b64(all)}.x` : await jwt(all, (how === "real" ? real : fake).privateKey, { alg: "RS256", kid: "k" });
    const code = crypto.randomUUID();
    this.codes.set(code, { token, challenge: asked.get("code_challenge")! });
    return `/auth/google/callback?${new URLSearchParams({ code, state: asked.get("state")! })}`;
  },
};
globalThis.fetch = async (input, init) => {
  const at = String(input);
  if (at === "https://www.googleapis.com/oauth2/v3/certs") return Response.json({ keys: [{ ...(await crypto.subtle.exportKey("jwk", real.publicKey)), kid: "k" }] });
  if (at !== "https://oauth2.googleapis.com/token") throw new Error(`no network in tests: ${at}`);
  const form = init!.body as URLSearchParams;
  const saved = google.codes.get(form.get("code")!);
  google.codes.delete(form.get("code")!);
  if (!saved || saved.challenge !== (await sha256(form.get("code_verifier")!)) || form.get("client_secret") !== "secret") return new Response("{}", { status: 400 });
  return Response.json({ id_token: saved.token });
};
