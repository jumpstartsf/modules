// Every table and every query. Rules that must hold when two requests race
// (one use of a code, a last admin, a limit) are inside one statement or one
// transaction, never checked first and then written.
import type { Database, Row, Statement } from "./db.ts";

export type Role = "admin" | "member";
export interface User { id: string; email: string; name: string }
export interface Company { id: string; name: string; role: Role }
export interface Session { user: User; /** The one they're working in. */ company: Company | null; companies: Company[] }
export interface Member extends User { role: Role }
export interface Invite { email: string; role: Role; expiresAt: string }
/** One that someone got, and hasn't answered. */
export interface Invitation { company: { id: string; name: string }; role: Role; /** Who invited them. */ from: string; expiresAt: string }

const HOUR = 3600_000;
const CODE_GUESSES = 5;
const CODE_MS = HOUR / 6;
const INVITE_MS = 7 * 24 * HOUR;

/** Add to the end. A step that has shipped never changes. */
export const MIGRATIONS: string[][] = [[
  // email: the address they proved last.
  `CREATE TABLE auth_users (id TEXT PRIMARY KEY, email TEXT NOT NULL, name TEXT NOT NULL, created_at BIGINT NOT NULL)`,
  // What signs someone in: 'email' with an address, 'google' with Google's own ID for the
  // account, which stays the same when the address changes. One of each for a user.
  `CREATE TABLE auth_identities (provider TEXT NOT NULL, subject TEXT NOT NULL, user_id TEXT NOT NULL REFERENCES auth_users (id) ON DELETE CASCADE, PRIMARY KEY (provider, subject))`,
  `CREATE UNIQUE INDEX auth_identities_user ON auth_identities (user_id, provider)`,
  `CREATE TABLE auth_companies (id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at BIGINT NOT NULL)`,
  `CREATE TABLE auth_members (company_id TEXT NOT NULL REFERENCES auth_companies (id) ON DELETE CASCADE, user_id TEXT NOT NULL REFERENCES auth_users (id) ON DELETE CASCADE, role TEXT NOT NULL CHECK (role IN ('admin', 'member')), created_at BIGINT NOT NULL, PRIMARY KEY (company_id, user_id))`,
  `CREATE INDEX auth_members_user ON auth_members (user_id)`,
  `CREATE TABLE auth_invites (company_id TEXT NOT NULL REFERENCES auth_companies (id) ON DELETE CASCADE, email TEXT NOT NULL, role TEXT NOT NULL CHECK (role IN ('admin', 'member')), invited_by TEXT NOT NULL REFERENCES auth_users (id) ON DELETE CASCADE, expires_at BIGINT NOT NULL, PRIMARY KEY (company_id, email))`,
  `CREATE INDEX auth_invites_email ON auth_invites (email)`,
  // id: a hash of the cookie's token, never the token.
  `CREATE TABLE auth_sessions (id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES auth_users (id) ON DELETE CASCADE, company_id TEXT, expires_at BIGINT NOT NULL)`,
  `CREATE INDEX auth_sessions_user ON auth_sessions (user_id)`,
  `CREATE INDEX auth_sessions_expiry ON auth_sessions (expires_at)`,
  `CREATE TABLE auth_codes (id TEXT PRIMARY KEY, email TEXT NOT NULL, code TEXT NOT NULL, guesses INTEGER NOT NULL, expires_at BIGINT NOT NULL)`,
  `CREATE INDEX auth_codes_expiry ON auth_codes (expires_at)`,
  `CREATE TABLE auth_limits (name TEXT PRIMARY KEY, used INTEGER NOT NULL, resets_at BIGINT NOT NULL)`,
]];

const q = (sql: string, ...args: unknown[]): Statement => ({ sql, args });
/** Makes changes to one company wait for each other: it locks the company's row until the transaction ends. */
const lock = (company: string) => q("UPDATE auth_companies SET name = name WHERE id = $1", company);
/** Still an admin, now that it's their turn: they were one when the request came in. */
const isAdmin = (company: string, user: string) => `EXISTS (SELECT 1 FROM auth_members a WHERE a.company_id = ${company} AND a.user_id = ${user} AND a.role = 'admin')`;

export function store(db: Database) {
  const user = (r: Row): User => ({ id: String(r.id), email: String(r.email), name: String(r.name) });
  const identity = async (provider: string, subject: string) => (await db.query(q("SELECT user_id FROM auth_identities WHERE provider = $1 AND subject = $2", provider, subject)))[0]?.user_id as string | undefined;
  const companies = (rows: Row[]) => rows.filter((r) => r.company_id).map((r): Company => ({ id: String(r.company_id), name: String(r.company_name), role: r.role as Role }));

  return {
    migrate: () => db.migrate(MIGRATIONS),

    /** Counts one use, and says whether it's within the limit. */
    async allow(name: string, max: number, ms: number): Promise<boolean> {
      const now = Date.now();
      const [r] = await db.query(q(
        `INSERT INTO auth_limits (name, used, resets_at) VALUES ($1, 1, $2)
         ON CONFLICT (name) DO UPDATE SET
           used = CASE WHEN auth_limits.resets_at <= $3 THEN 1 ELSE auth_limits.used + 1 END,
           resets_at = CASE WHEN auth_limits.resets_at <= $3 THEN excluded.resets_at ELSE auth_limits.resets_at END
         RETURNING used`, name, now + ms, now));
      return Number(r!.used) <= max;
    },

    async saveCode(id: string, email: string, code: string) {
      const now = Date.now();
      await db.batch([
        q("DELETE FROM auth_codes WHERE expires_at <= $1", now),
        q("DELETE FROM auth_limits WHERE resets_at <= $1", now),
        q("INSERT INTO auth_codes (id, email, code, guesses, expires_at) VALUES ($1, $2, $3, 0, $4)", id, email, code, now + CODE_MS),
      ]);
    },
    /** Uses up one guess. The code to compare with, or null when it's gone, expired or out of guesses. */
    async guessCode(id: string): Promise<{ email: string; code: string } | null> {
      const [r] = await db.query(q("UPDATE auth_codes SET guesses = guesses + 1 WHERE id = $1 AND guesses < $2 AND expires_at > $3 RETURNING email, code", id, CODE_GUESSES, Date.now()));
      return r ? { email: String(r.email), code: String(r.code) } : null;
    },
    /** True for the one request that gets to use the code. */
    useCode: async (id: string) => (await db.query(q("DELETE FROM auth_codes WHERE id = $1 RETURNING id", id))).length === 1,

    /** The user with this proven address, made if new. */
    async signIn(p: { email: string; name: string; google?: string }): Promise<string> {
      const [provider, subject] = p.google === undefined ? ["email", p.email] : ["google", p.google];
      let id = await identity(provider!, subject!);
      if (!id) {
        const made = crypto.randomUUID();
        // A new Google account belongs to the user with its address, unless that user has
        // another Google account: then the address has gone to someone new.
        const owner = `(SELECT e.user_id FROM auth_identities e WHERE e.provider = 'email' AND e.subject = $4 AND NOT EXISTS (SELECT 1 FROM auth_identities g WHERE g.provider = 'google' AND g.user_id = e.user_id))`;
        await db.batch([
          q("INSERT INTO auth_users (id, email, name, created_at) VALUES ($1, $2, $3, $4)", made, p.email, p.name, Date.now()),
          p.google === undefined
            ? q("INSERT INTO auth_identities (provider, subject, user_id) VALUES ('email', $1, $2) ON CONFLICT DO NOTHING", p.email, made)
            : q(`INSERT INTO auth_identities (provider, subject, user_id) VALUES ($1, $2, COALESCE(${owner}, $3)) ON CONFLICT DO NOTHING`, "google", p.google, made, p.email),
          // Not needed when the address had a user, or another request was first.
          q("DELETE FROM auth_users WHERE id = $1 AND NOT EXISTS (SELECT 1 FROM auth_identities WHERE user_id = $1)", made),
        ]);
        id = await identity(provider!, subject!);
        if (!id) throw new Error("two different Google accounts signed in with one address at the same moment");
      }
      if (p.google !== undefined) {
        // Google says who has this address now. Whoever gets an old one next must not get the
        // account that had it, so it moves away from that account.
        const lost = `provider = 'email' AND subject = $1 AND user_id <> $2 AND user_id IN (SELECT g.user_id FROM auth_identities g WHERE g.provider = 'google')`;
        await db.batch([
          q("DELETE FROM auth_identities WHERE provider = 'email' AND user_id = $1 AND subject <> $2", id, p.email),
          q(`DELETE FROM auth_sessions WHERE user_id IN (SELECT user_id FROM auth_identities WHERE ${lost})`, p.email, id),
          q(`DELETE FROM auth_identities WHERE ${lost}`, p.email, id),
          q("INSERT INTO auth_identities (provider, subject, user_id) VALUES ('email', $1, $2) ON CONFLICT DO NOTHING", p.email, id),
          q("UPDATE auth_users SET email = $1, name = CASE WHEN name = '' THEN $2 ELSE name END WHERE id = $3", p.email, p.name, id),
        ]);
      }
      return id;
    },

    async startSession(id: string, user: string, ms: number) {
      const now = Date.now();
      await db.batch([
        q("DELETE FROM auth_sessions WHERE expires_at <= $1", now),
        q("INSERT INTO auth_sessions (id, user_id, expires_at) VALUES ($1, $2, $3)", id, user, now + ms),
      ]);
    },
    async session(id: string): Promise<Session | null> {
      const rows = await db.query(q(
        `SELECT u.id, u.email, u.name, s.company_id AS active, c.id AS company_id, c.name AS company_name, m.role
         FROM auth_sessions s JOIN auth_users u ON u.id = s.user_id
         LEFT JOIN auth_members m ON m.user_id = u.id LEFT JOIN auth_companies c ON c.id = m.company_id
         WHERE s.id = $1 AND s.expires_at > $2 ORDER BY m.created_at, c.id`, id, Date.now()));
      if (!rows[0]) return null;
      const all = companies(rows);
      // Never another company than the one they chose: what they do next was meant for that one.
      const { active } = rows[0];
      return { user: user(rows[0]), company: (active ? all.find((c) => c.id === active) : all[0]) ?? null, companies: all };
    },
    endSession: (id: string) => db.query(q("DELETE FROM auth_sessions WHERE id = $1", id)),
    endSessions: (user: string) => db.query(q("DELETE FROM auth_sessions WHERE user_id = $1", user)),
    /** False unless they belong to it. */
    pickCompany: async (session: string, user: string, company: string) =>
      (await db.query(q("UPDATE auth_sessions SET company_id = $1 WHERE id = $2 AND EXISTS (SELECT 1 FROM auth_members WHERE company_id = $1 AND user_id = $3) RETURNING id", company, session, user))).length === 1,

    /** Makes a company, with its first admin working in it. */
    async addCompany(name: string, user: string, session: string): Promise<string> {
      const id = crypto.randomUUID();
      const now = Date.now();
      await db.batch([
        q("INSERT INTO auth_companies (id, name, created_at) VALUES ($1, $2, $3)", id, name, now),
        q("INSERT INTO auth_members (company_id, user_id, role, created_at) VALUES ($1, $2, 'admin', $3)", id, user, now),
        q("UPDATE auth_sessions SET company_id = $1 WHERE id = $2", id, session),
      ]);
      return id;
    },
    async members(company: string): Promise<Member[]> {
      const rows = await db.query(q("SELECT u.id, u.email, u.name, m.role FROM auth_members m JOIN auth_users u ON u.id = m.user_id WHERE m.company_id = $1 ORDER BY u.email", company));
      return rows.map((r) => ({ ...user(r), role: r.role as Role }));
    },
    async invites(company: string): Promise<Invite[]> {
      const rows = await db.query(q("SELECT email, role, expires_at FROM auth_invites WHERE company_id = $1 AND expires_at > $2 ORDER BY email", company, Date.now()));
      return rows.map((r) => ({ email: String(r.email), role: r.role as Role, expiresAt: new Date(Number(r.expires_at)).toISOString() }));
    },
    /** Invites an address, or renews its invitation. False when they already belong. */
    async invite(company: string, by: string, email: string, role: Role): Promise<boolean> {
      const [, rows] = await db.batch([lock(company), q(
        `INSERT INTO auth_invites (company_id, email, role, invited_by, expires_at)
         SELECT $1, $2, $3, $4, CAST($5 AS BIGINT) WHERE ${isAdmin("$1", "$4")}
         AND NOT EXISTS (SELECT 1 FROM auth_members m JOIN auth_users u ON u.id = m.user_id WHERE m.company_id = $1 AND u.email = $2)
         ON CONFLICT (company_id, email) DO UPDATE SET role = excluded.role, invited_by = excluded.invited_by, expires_at = excluded.expires_at RETURNING email`,
        company, email, role, by, Date.now() + INVITE_MS)]);
      return rows!.length === 1;
    },
    cancelInvite: (company: string, by: string, email: string) =>
      db.batch([lock(company), q(`DELETE FROM auth_invites WHERE company_id = $1 AND email = $2 AND ${isAdmin("$1", "$3")}`, company, email, by)]),

    /** What this person was invited to. */
    async invitations(user: string): Promise<Invitation[]> {
      const rows = await db.query(q(
        `SELECT c.id, c.name, i.role, i.expires_at, b.email AS invited_by FROM auth_users u JOIN auth_invites i ON i.email = u.email
         JOIN auth_companies c ON c.id = i.company_id JOIN auth_users b ON b.id = i.invited_by
         WHERE u.id = $1 AND i.expires_at > $2 ORDER BY c.name, c.id`, user, Date.now()));
      return rows.map((r) => ({ company: { id: String(r.id), name: String(r.name) }, role: r.role as Role, from: String(r.invited_by), expiresAt: new Date(Number(r.expires_at)).toISOString() }));
    },
    /** Joins the company and starts working in it. False when the invitation is gone. */
    async accept(company: string, user: string, session: string): Promise<boolean> {
      const now = Date.now();
      const mine = "company_id = $1 AND email = (SELECT email FROM auth_users WHERE id = $2)";
      const [, rows] = await db.batch([
        lock(company),
        q(`INSERT INTO auth_members (company_id, user_id, role, created_at) SELECT company_id, $2, role, CAST($3 AS BIGINT) FROM auth_invites WHERE ${mine} AND expires_at > CAST($3 AS BIGINT) ON CONFLICT DO NOTHING RETURNING user_id`, company, user, now),
        q(`DELETE FROM auth_invites WHERE ${mine}`, company, user),
        q("UPDATE auth_sessions SET company_id = $1 WHERE id = $2 AND EXISTS (SELECT 1 FROM auth_members WHERE company_id = $1 AND user_id = $3)", company, session, user),
      ]);
      return rows!.length === 1;
    },
    decline: (company: string, user: string) => db.query(q("DELETE FROM auth_invites WHERE company_id = $1 AND email = (SELECT email FROM auth_users WHERE id = $2)", company, user)),

    /** False when they don't belong, or are the last admin. The invitations an admin sent end with their role. */
    async setRole(company: string, by: string, user: string, role: Role): Promise<boolean> {
      const [, rows] = await db.batch([lock(company), q(
        `UPDATE auth_members SET role = $1 WHERE company_id = $2 AND user_id = $3 AND ${isAdmin("$2", "$4")}
         AND ($1 = 'admin' OR EXISTS (SELECT 1 FROM auth_members o WHERE o.company_id = $2 AND o.role = 'admin' AND o.user_id <> $3)) RETURNING user_id`, role, company, user, by),
        q(`DELETE FROM auth_invites WHERE company_id = $1 AND invited_by = $2 AND NOT ${isAdmin("$1", "$2")}`, company, user)]);
      return rows!.length === 1;
    },
    /**
     * False when they don't belong, or are the last admin. An admin removes anyone; anyone may leave.
     * Their sessions end too, so an old one never works again if the address is invited later.
     */
    async removeMember(company: string, by: string, user: string): Promise<boolean> {
      const gone = "NOT EXISTS (SELECT 1 FROM auth_members m WHERE m.company_id = $1 AND m.user_id = $2)";
      const [, rows] = await db.batch([lock(company), q(
        `DELETE FROM auth_members WHERE company_id = $1 AND user_id = $2 AND ($2 = $3 OR ${isAdmin("$1", "$3")})
         AND EXISTS (SELECT 1 FROM auth_members o WHERE o.company_id = $1 AND o.role = 'admin' AND o.user_id <> $2) RETURNING user_id`, company, user, by),
        q(`DELETE FROM auth_invites WHERE company_id = $1 AND (invited_by = $2 OR email = (SELECT email FROM auth_users WHERE id = $2)) AND ${gone}`, company, user)]);
      if (rows!.length !== 1) return false;
      await db.query(q("DELETE FROM auth_sessions WHERE user_id = $1", user));
      return true;
    },
  };
}
export type Store = ReturnType<typeof store>;
