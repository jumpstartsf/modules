// "Sign in with Google": the trip to Google and back. One random token in the
// browser's cookie makes the state, the nonce and the PKCE verifier, so an
// answer from Google counts only in the browser that asked, and only once.
import { hash, readJwt, sha256 } from "./crypto.ts";

export interface GoogleConfig { clientId: string; clientSecret: string }
export interface GooglePerson { subject: string; email: string; name: string }

/** A reason the sign-in page can explain. */
export class GoogleError extends Error {
  readonly code: "cancelled" | "expired" | "failed" | "unverified";
  constructor(code: GoogleError["code"], message: string = code) {
    super(message);
    this.code = code;
  }
}

const back = (origin: string) => `${origin}/auth/google/callback`;

export async function googleUrl(config: GoogleConfig, origin: string, flow: string): Promise<string> {
  const url = new URL("https://accounts.google.com/o/oauth2/v2/auth");
  url.search = new URLSearchParams({
    client_id: config.clientId, redirect_uri: back(origin), response_type: "code", scope: "openid email profile", prompt: "select_account",
    state: await hash("state", flow), nonce: await hash("nonce", flow),
    code_challenge: await sha256(await hash("verifier", flow)), code_challenge_method: "S256",
  }).toString();
  return url.toString();
}

let certs: { at: number; keys: JsonWebKey[] } | undefined;
async function googleKeys() {
  if (certs && Date.now() - certs.at < 3600_000) return certs.keys;
  const r = await fetch("https://www.googleapis.com/oauth2/v3/certs", { signal: AbortSignal.timeout(10_000) });
  if (!r.ok) throw new GoogleError("failed", `Google's keys: ${r.status}`);
  certs = { at: Date.now(), keys: ((await r.json()) as { keys: JsonWebKey[] }).keys };
  return certs.keys;
}

/** Who Google says came back. */
export async function googlePerson(config: GoogleConfig, origin: string, flow: string | null, answer: URLSearchParams): Promise<GooglePerson> {
  if (!flow || answer.get("state") !== (await hash("state", flow))) throw new GoogleError("expired");
  const code = answer.get("code");
  if (!code) throw new GoogleError("cancelled");
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST", signal: AbortSignal.timeout(10_000),
    body: new URLSearchParams({
      code, client_id: config.clientId, client_secret: config.clientSecret, redirect_uri: back(origin),
      grant_type: "authorization_code", code_verifier: await hash("verifier", flow),
    }),
  });
  if (!r.ok) throw new GoogleError("failed", `Google refused the code: ${r.status}`);
  const claims = await readJwt(((await r.json()) as { id_token: string }).id_token, await googleKeys())
    .catch((e: Error) => { throw new GoogleError("failed", e.message); });
  return person(claims, config.clientId, await hash("nonce", flow));
}

export function person(c: Record<string, unknown>, clientId: string, nonce: string, now = Date.now()): GooglePerson {
  const ours = ["https://accounts.google.com", "accounts.google.com"].includes(String(c.iss)) && c.aud === clientId && c.nonce === nonce;
  if (!ours || typeof c.exp !== "number" || c.exp * 1000 < now || typeof c.sub !== "string") throw new GoogleError("failed", "not a token for this sign-in");
  const email = typeof c.email === "string" ? c.email.toLowerCase() : "";
  // Google speaks for its own addresses, and for a company's when the company
  // runs the account (hd). Anyone who once got mail at a work address can make
  // a personal account with it, and keep it after they leave.
  const vouched = c.email_verified === true && (email.endsWith("@gmail.com") || (typeof c.hd === "string" && !!c.hd));
  if (!email || !vouched) throw new GoogleError("unverified");
  return { subject: c.sub, email, name: typeof c.name === "string" ? c.name.trim().slice(0, 120) : "" };
}
