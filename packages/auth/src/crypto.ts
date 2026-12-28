// Random tokens and hashes, with the Web Crypto that Node and Cloudflare share.
const bytes = (s: string) => new TextEncoder().encode(s);

export const toB64url = (b: Uint8Array) =>
  btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
export const fromB64url = (s: string) =>
  Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));

const random = (n: number) => crypto.getRandomValues(new Uint8Array(n));

/** 32 random bytes: what a cookie holds. */
export const newToken = () => toB64url(random(32));
export const isToken = (s: string | undefined): s is string => !!s && /^[A-Za-z0-9_-]{43}$/.test(s);

/**
 * What the database keeps in place of a token, so a copy of it signs nobody in.
 * `use` keeps a token made for one thing from working for another.
 */
export const hash = async (use: string, ...parts: string[]) =>
  toB64url(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes([use, ...parts].join("\n")))));

export const sha256 = async (s: string) => toB64url(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes(s))));

// 32 letters and digits without 0, 1, I and O, which look like others.
const LETTERS = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";
/** Six of 32 letters: a billion codes, so the few guesses allowed are worth nothing. */
export const newCode = () => [...random(6)].map((n) => LETTERS[n % 32]).join("");
export const cleanCode = (s: string) => s.toUpperCase().replace(/[^A-Z0-9]/g, "");

export function same(a: string, b: string) {
  if (a.length !== b.length) return false;
  let x = 0;
  for (let i = 0; i < a.length; i++) x |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return x === 0;
}

interface Jwk extends JsonWebKey { kid?: string }

/** The claims of a token signed (RS256) by one of these keys, or an error. */
export async function readJwt(token: string, keys: Jwk[]): Promise<Record<string, unknown>> {
  const [head, body, signature] = token.split(".");
  if (!head || !body || !signature) throw new Error("not a token");
  const json = (part: string) => JSON.parse(new TextDecoder().decode(fromB64url(part)));
  const { alg, kid } = json(head) as { alg?: string; kid?: string };
  const jwk = keys.find((k) => k.kid === kid);
  if (alg !== "RS256" || !kid || !jwk) throw new Error("signed with an unknown key");
  const rsa = { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" };
  const key = await crypto.subtle.importKey("jwk", { kty: "RSA", n: jwk.n, e: jwk.e }, rsa, false, ["verify"]);
  if (!(await crypto.subtle.verify(rsa.name, key, fromB64url(signature), bytes(`${head}.${body}`)))) throw new Error("bad signature");
  return json(body) as Record<string, unknown>;
}
