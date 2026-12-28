// Sign-in for a SaaS app, inside the app: the /auth routes, and `session` to
// ask who a request is from.
import type { IncomingMessage, ServerResponse } from "node:http";
import { cleanCode, fromB64url, hash, isToken, newCode, newToken, same, toB64url } from "./crypto.ts";
import type { Database } from "./db.ts";
import { codeEmail, inviteEmail, printEmail, type SendEmail } from "./email.ts";
import { GoogleError, googlePerson, googleUrl, type GoogleConfig } from "./google.ts";
import { answer, header, pathOf, type AnyRequest } from "./node.ts";
import { invitationsPage, loginPage } from "./page.ts";
import { store, type Role, type Session } from "./store.ts";

export { d1, postgres, type D1, type Database } from "./db.ts";
export { cloudflareEmail, printEmail, ses, type Email, type EmailBinding, type SendEmail } from "./email.ts";
export type { GoogleConfig } from "./google.ts";
export type { Company, Invitation, Invite, Member, Role, Session, User } from "./store.ts";

export interface AuthConfig {
  /** Your app's name, on the sign-in page and in emails. */
  app: string;
  /** Where people open your app: https://app.acme.com, or http://localhost:8080 on your machine. */
  url: string;
  database: Database;
  /** Turns on "Continue with Google". */
  google?: GoogleConfig | undefined;
  /** Turns on codes by email, and invitations. */
  sendEmail?: SendEmail | undefined;
  /** How long a sign-in lasts, in hours. A week unless you set it. */
  sessionHours?: number;
  /** Your own sign-in page, such as /login. It gets ?return= and ?error=. */
  loginPage?: string;
}

const HOUR = 3600_000;
const DAY = 24 * HOUR;
const CODES_AN_HOUR = 10;
const INVITES_A_DAY = 30;
const INVITES_TO_ONE_ADDRESS = 10;
const COMPANIES_A_DAY = 10;

/** An answer that isn't yes. */
class Refused extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

const json = (body: unknown, status = 200, cookies: string[] = []) =>
  new Response(JSON.stringify(body), { status, headers: [["content-type", "application/json"], ["cache-control", "no-store"], ...cookies.map((c): [string, string] => ["set-cookie", c])] });

const text = (v: unknown, max: number) => (typeof v === "string" ? v.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, " ").trim().slice(0, max) : "");

function address(v: unknown): string {
  const email = typeof v === "string" ? v.trim().toLowerCase() : "";
  if (email.length > 254 || !/^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$/.test(email)) throw new Refused(400, "Enter an email address");
  return email;
}

function role(v: unknown): Role {
  if (v !== "admin" && v !== "member") throw new Refused(400, "role is admin or member");
  return v;
}

export function createAuth(config: AuthConfig) {
  const { origin, protocol, hostname } = new URL(config.url);
  const local = protocol === "http:" && ["localhost", "127.0.0.1"].includes(hostname);
  if (protocol !== "https:" && !local) throw new Error("auth: url must start with https://, except on localhost");
  if (!config.google && !config.sendEmail) throw new Error("auth: set google, sendEmail or both, or nobody can sign in");
  if (config.google && !(config.google.clientId && config.google.clientSecret)) throw new Error("auth: google needs both clientId and clientSecret");
  if (config.sendEmail === printEmail && !local) throw new Error("auth: printEmail only works on localhost, because it writes sign-in codes to the log");

  const db = store(config.database);
  const sessionMs = (config.sessionHours ?? 168) * HOUR;
  const login = config.loginPage ?? "/auth/login";

  // __Host-: the browser takes the cookie only over HTTPS and from this exact
  // host, so another subdomain can't plant one. Plain http has no such cookie.
  const cookieName = (name: string) => `${local ? "" : "__Host-"}auth_${name}`;
  const setCookie = (name: string, value: string, seconds: number) =>
    `${cookieName(name)}=${value}; Path=/; Max-Age=${seconds}; HttpOnly; ${local ? "" : "Secure; "}SameSite=Lax`;
  function readCookie(req: AnyRequest, name: string): string | undefined {
    const start = `${cookieName(name)}=`;
    return header(req, "cookie")?.split(/; */).find((c) => c.startsWith(start))?.slice(start.length);
  }

  /** A change that another website, or another subdomain, made the browser send. */
  function crossSite(req: AnyRequest): boolean {
    if (["GET", "HEAD", "OPTIONS"].includes(req.method ?? "GET")) return false;
    const from = header(req, "origin");
    const site = header(req, "sec-fetch-site");
    return (from !== null && from !== origin) || (site !== null && site !== "same-origin" && site !== "none");
  }

  /** A page of this app, never another site. */
  function safeReturn(path: string | null | undefined): string {
    if (!path || !/^\/(?![/\\])[\x21-\x7e]*$/.test(path) || path.includes("\\")) return "/";
    const url = new URL(path, origin);
    return url.origin === origin && !url.pathname.startsWith("//") ? url.pathname + url.search + url.hash : "/";
  }
  const loginWith = (params: Record<string, string>) => `${login}${login.includes("?") ? "&" : "?"}${new URLSearchParams(params)}`;
  /** Where someone who just signed in goes: first to the invitations they haven't answered. */
  async function next(user: string, back: string): Promise<string> {
    if (back.startsWith("/auth/invitations") || !(await db.invitations(user)).length) return back;
    return `/auth/invitations?${new URLSearchParams({ return: back })}`;
  }
  const go = (path: string, cookies: string[] = []) =>
    new Response(null, { status: 302, headers: [["location", origin + path], ["cache-control", "no-store"], ...cookies.map((c): [string, string] => ["set-cookie", c])] });

  async function current(req: AnyRequest) {
    const token = readCookie(req, "session");
    if (!isToken(token) || crossSite(req)) return null;
    const id = await hash("session", token);
    const session = await db.session(id);
    return session && { ...session, id };
  }

  /** Signs a proven address in: a new session, in place of the browser's old one. */
  async function signIn(req: Request, who: { email: string; name: string; google?: string }): Promise<{ user: string; cookie: string }> {
    const user = await db.signIn(who);
    const old = readCookie(req, "session");
    if (isToken(old)) await db.endSession(await hash("session", old));
    const token = newToken();
    await db.startSession(await hash("session", token), user, sessionMs);
    return { user, cookie: setCookie("session", token, sessionMs / 1000) };
  }

  type Me = Session & { id: string };
  const adminOf = (me: Me) => {
    if (me.company?.role !== "admin") throw new Refused(403, "Only an admin of the company can do this");
    return me.company;
  };
  const send = async (email: Parameters<SendEmail>[0]) => {
    if (!config.sendEmail) throw new Refused(404, "Email isn't set up");
    await config.sendEmail(email).catch((e) => {
      console.error("auth: the email wasn't sent:", e);
      throw new Refused(502, "We couldn't send the email. Try again in a minute.");
    });
  };

  // ---- Routes anyone can call -----------------------------------------------------

  const open: Record<string, (req: Request, url: URL, body: Record<string, unknown>) => Promise<Response>> = {
    "GET /auth/login": async (_, url) => loginPage({ app: config.app, google: !!config.google, email: !!config.sendEmail, back: safeReturn(url.searchParams.get("return")), error: url.searchParams.get("error") }),

    "GET /auth/session": async (req) => {
      const me = await current(req);
      return json(me && { user: me.user, company: me.company, companies: me.companies, invitations: await db.invitations(me.user.id) });
    },

    "GET /auth/invitations": async (req, url) => {
      const me = await current(req);
      if (!me) return go(loginWith({ return: "/auth/invitations" }));
      const back = safeReturn(url.searchParams.get("return"));
      const list = await db.invitations(me.user.id);
      return list.length ? invitationsPage({ app: config.app, email: me.user.email, list, back }) : go(back);
    },

    "GET /auth/google": async (_, url) => {
      if (!config.google) throw new Refused(404, "Google sign-in isn't set up");
      const flow = newToken();
      const back = toB64url(new TextEncoder().encode(safeReturn(url.searchParams.get("return")).slice(0, 1000)));
      return new Response(null, { status: 302, headers: { location: await googleUrl(config.google, origin, flow), "cache-control": "no-store", "set-cookie": setCookie("google", `${flow}.${back}`, 600) } });
    },

    "GET /auth/google/callback": async (req, url) => {
      if (!config.google) throw new Refused(404, "Google sign-in isn't set up");
      const [flow, back = ""] = (readCookie(req, "google") ?? "").split(".");
      const done = setCookie("google", "", 0);
      const page = safeReturn(new TextDecoder().decode(fromB64url(/^[\w-]*$/.test(back) ? back : "")));
      try {
        const { subject, ...who } = await googlePerson(config.google, origin, isToken(flow) ? flow : null, url.searchParams);
        const { user, cookie } = await signIn(req, { ...who, google: subject });
        return go(await next(user, page), [cookie, done]);
      } catch (e) {
        if (!(e instanceof GoogleError)) throw e;
        if (e.code === "failed") console.error("auth: Google sign-in failed:", e.message);
        return go(loginWith({ error: e.code, ...(page === "/" ? {} : { return: page }) }), [done]);
      }
    },

    "POST /auth/email": async (_, __, body) => {
      const email = address(body.email);
      if (!config.sendEmail) throw new Refused(404, "Sign-in by email isn't set up");
      if (!(await db.allow(`code ${email}`, CODES_AN_HOUR, HOUR))) throw new Refused(429, "That's a lot of codes for one address. Try again in an hour.");
      // The code works only with this browser's cookie, so nobody else can try to guess it.
      const flow = newToken();
      const code = newCode();
      await db.saveCode(await hash("code id", flow), email, await hash("code", flow, code));
      await send(codeEmail(config.app, email, code));
      return json({ sent: true }, 200, [setCookie("code", flow, 600)]);
    },

    "POST /auth/email/verify": async (req, _, body) => {
      const flow = readCookie(req, "code");
      const wrong = new Refused(400, "That code isn't right, or it has expired. Check it, or ask for a new one.");
      if (!isToken(flow)) throw wrong;
      const id = await hash("code id", flow);
      const saved = await db.guessCode(id);
      const given = await hash("code", flow, cleanCode(text(body.code, 20)));
      if (!saved || !same(saved.code, given) || !(await db.useCode(id))) throw wrong;
      const { user, cookie } = await signIn(req, { email: saved.email, name: "" });
      return json({ next: await next(user, safeReturn(typeof body.return === "string" ? body.return : null)) }, 200, [cookie, setCookie("code", "", 0)]);
    },

    "POST /auth/logout": async (req) => {
      const token = readCookie(req, "session");
      if (isToken(token)) await db.endSession(await hash("session", token));
      return json({ ok: true }, 200, [setCookie("session", "", 0)]);
    },
  };

  // ---- Routes for someone signed in ---------------------------------------------------

  const signedIn: Record<string, (me: Me, body: Record<string, unknown>) => Promise<Response>> = {
    "POST /auth/logout/everywhere": async (me) => {
      await db.endSessions(me.user.id);
      return json({ ok: true }, 200, [setCookie("session", "", 0)]);
    },
    "POST /auth/companies": async (me, body) => {
      const name = text(body.name, 80);
      if (!name) throw new Refused(400, "Give the company a name");
      if (!(await db.allow(`companies ${me.user.id}`, COMPANIES_A_DAY, DAY))) throw new Refused(429, "That's a lot of companies for one day. Try again tomorrow.");
      return json({ id: await db.addCompany(name, me.user.id, me.id) }, 201);
    },
    "POST /auth/company": async (me, body) => {
      if (!(await db.pickCompany(me.id, me.user.id, text(body.id, 40)))) throw new Refused(404, "You don't belong to that company");
      return json({ ok: true });
    },
    "POST /auth/invitations/accept": async (me, body) => {
      if (!(await db.accept(text(body.id, 40), me.user.id, me.id))) throw new Refused(404, "This invitation has expired, or was cancelled");
      return json({ ok: true });
    },
    "POST /auth/invitations/decline": async (me, body) => {
      await db.decline(text(body.id, 40), me.user.id);
      return json({ ok: true });
    },
    "GET /auth/people": async (me) => {
      if (!me.company) throw new Refused(404, "You don't belong to a company yet");
      const [members, invites] = await Promise.all([db.members(me.company.id), me.company.role === "admin" ? db.invites(me.company.id) : []]);
      return json({ members, invites });
    },
    "POST /auth/invites": async (me, body) => {
      const company = adminOf(me);
      const email = address(body.email);
      const as = role(body.role ?? "member");
      if (!config.sendEmail) throw new Refused(404, "Email isn't set up");
      if (!(await db.allow(`invites ${me.user.id}`, INVITES_A_DAY, DAY))) throw new Refused(429, "That's a lot of invitations for one day. Try again tomorrow.");
      if (!(await db.allow(`invited ${email}`, INVITES_TO_ONE_ADDRESS, DAY))) throw new Refused(429, "This address got a lot of invitations today. Try again tomorrow.");
      if (!(await db.invite(company.id, me.user.id, email, as))) throw new Refused(409, "They already belong to this company");
      await send(inviteEmail(config.app, email, company.name, me.user.email, `${origin}/auth/invitations`));
      return json({ ok: true }, 201);
    },
    "POST /auth/invites/cancel": async (me, body) => {
      await db.cancelInvite(adminOf(me).id, me.user.id, address(body.email));
      return json({ ok: true });
    },
    "POST /auth/people/role": async (me, body) => {
      if (!(await db.setRole(adminOf(me).id, me.user.id, text(body.id, 40), role(body.role)))) throw new Refused(409, "They don't belong to this company, or are its only admin");
      return json({ ok: true });
    },
    /** An admin removes anyone; anyone may leave. */
    "POST /auth/people/remove": async (me, body) => {
      const id = text(body.id, 40);
      const company = id === me.user.id && me.company ? me.company : adminOf(me);
      if (!(await db.removeMember(company.id, me.user.id, id))) throw new Refused(409, "They don't belong to this company, or are its only admin");
      return json({ ok: true });
    },
  };

  /** Answers every request under /auth. */
  async function handler(req: Request): Promise<Response> {
    try {
      const url = new URL(req.url);
      const route = `${req.method} ${url.pathname}`;
      if (crossSite(req)) throw new Refused(403, "This request came from another site");
      const body = async () => {
        if (req.method !== "POST") return {};
        const v: unknown = JSON.parse((await req.text()).slice(0, 10_000) || "{}");
        return v && typeof v === "object" ? (v as Record<string, unknown>) : {};
      };
      const read = () => body().catch(() => { throw new Refused(400, "Send JSON"); });
      if (Object.hasOwn(open, route)) return await open[route]!(req, url, await read());
      if (!Object.hasOwn(signedIn, route)) throw new Refused(404, "Not found");
      // The body first: someone who sends it slowly may have been removed by the time it's here.
      const sent = await read();
      const me = await current(req);
      if (!me) throw new Refused(401, "Sign in first");
      return await signedIn[route]!(me, sent);
    } catch (e) {
      if (e instanceof Refused) return json({ error: e.message }, e.status);
      console.error("auth:", e);
      return json({ error: "Something went wrong. Try again." }, 500);
    }
  }

  return {
    /** Creates or updates the auth_ tables. Run it when your app starts. */
    migrate: () => db.migrate(),
    handler,
    /** The same for Node's own server, Express and Fastify. Requests outside /auth go to `next`. */
    async node(req: IncomingMessage, res: ServerResponse, next?: () => void): Promise<void> {
      if (/^\/auth(\/|\?|$)/.test(pathOf(req))) return answer(handler, origin, req, res);
      next?.();
    },
    /** Who a request is from, or null. Null too for a change that another website sent. */
    async session(req: AnyRequest): Promise<Session | null> {
      const me = await current(req);
      return me && { user: me.user, company: me.company, companies: me.companies };
    },
  };
}
export type Auth = ReturnType<typeof createAuth>;
