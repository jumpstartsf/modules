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

const HOUR = 3600_000;
const CODE_GUESSES = 5;
const CODE_MS = HOUR / 6;
const INVITE_MS = 7 * 24 * HOUR;

/** Add to the end. A step that has shipped never changes. */
export const MIGRATIONS: string[][] = [[
  `CREATE TABLE auth_users (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, created_at BIGINT NOT NULL)`,
  // A person's Google account. Google's own ID for it stays the same when the address changes.
  `CREATE TABLE auth_identities (provider TEXT NOT NULL, subject TEXT NOT NULL, user_id TEXT NOT NULL REFERENCES auth_users (id) ON DELETE CASCADE, PRIMARY KEY (provider, subject))`,
  `CREATE INDEX auth_identities_user ON auth_identities (user_id)`,
  `CREATE TABLE auth_companies (id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at BIGINT NOT NULL)`,
  `CREATE TABLE auth_members (company_id TEXT NOT NULL REFERENCES auth_companies (id) ON DELETE CASCADE, user_id TEXT NOT NULL REFERENCES auth_users (id) ON DELETE CASCADE, role TEXT NOT NULL CHECK (role IN ('admin', 'member')), created_at BIGINT NOT NULL, PRIMARY KEY (company_id, user_id))`,
  `CREATE INDEX auth_members_user ON auth_members (user_id)`,
  `CREATE TABLE auth_invites (company_id TEXT NOT NULL REFERENCES auth_companies (id) ON DELETE CASCADE, email TEXT NOT NULL, role TEXT NOT NULL CHECK (role IN ('admin', 'member')), expires_at BIGINT NOT NULL, PRIMARY KEY (company_id, email))`,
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

export function store(db: Database) {
  const user = (r: Row): User => ({ id: String(r.id), email: String(r.email), name: String(r.name) });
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

    /** The user with this proven address, made if new. Joins the companies that invited it. */
    async signIn(p: { email: string; name: string; google?: string }): Promise<string> {
      const now = Date.now();
      const known = async () => p.google === undefined ? undefined
        : (await db.query(q("SELECT user_id FROM auth_identities WHERE provider = 'google' AND subject = $1", p.google)))[0]?.user_id as string | undefined;
      let id = await known();
      if (id) {
        // Follow a changed address, so whoever gets the old one next doesn't get this account.
        await db.query(q("UPDATE auth_users SET email = $1 WHERE id = $2 AND NOT EXISTS (SELECT 1 FROM auth_users WHERE email = $1)", p.email, id));
      } else {
        const make = [q("INSERT INTO auth_users (id, email, name, created_at) VALUES ($1, $2, $3, $4) ON CONFLICT (email) DO NOTHING", crypto.randomUUID(), p.email, p.name, now)];
        if (p.google !== undefined) make.push(q("INSERT INTO auth_identities (provider, subject, user_id) SELECT 'google', $1, id FROM auth_users WHERE email = $2 ON CONFLICT DO NOTHING", p.google, p.email));
        await db.batch(make);
        id = (await known()) ?? String((await db.query(q("SELECT id FROM auth_users WHERE email = $1", p.email)))[0]!.id);
      }
      const join = [
        q("INSERT INTO auth_members (company_id, user_id, role, created_at) SELECT company_id, $1, role, CAST($2 AS BIGINT) FROM auth_invites WHERE email = $3 AND expires_at > CAST($2 AS BIGINT) ON CONFLICT DO NOTHING", id, now, p.email),
        q("DELETE FROM auth_invites WHERE email = $1 AND company_id IN (SELECT company_id FROM auth_members WHERE user_id = $2)", p.email, id),
      ];
      if (p.name) join.push(q("UPDATE auth_users SET name = $1 WHERE id = $2 AND name = ''", p.name, id));
      await db.batch(join);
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
      return { user: user(rows[0]), company: all.find((c) => c.id === rows[0]!.active) ?? all[0] ?? null, companies: all };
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
    invite: async (company: string, email: string, role: Role) => (await db.query(q(
      `INSERT INTO auth_invites (company_id, email, role, expires_at)
       SELECT $1, $2, $3, CAST($4 AS BIGINT) WHERE NOT EXISTS (SELECT 1 FROM auth_members m JOIN auth_users u ON u.id = m.user_id WHERE m.company_id = $1 AND u.email = $2)
       ON CONFLICT (company_id, email) DO UPDATE SET role = excluded.role, expires_at = excluded.expires_at RETURNING email`,
      company, email, role, Date.now() + INVITE_MS))).length === 1,
    cancelInvite: (company: string, email: string) => db.query(q("DELETE FROM auth_invites WHERE company_id = $1 AND email = $2", company, email)),

    /** False when they don't belong, or are the last admin. */
    async setRole(company: string, user: string, role: Role): Promise<boolean> {
      const [, rows] = await db.batch([lock(company), q(
        `UPDATE auth_members SET role = $1 WHERE company_id = $2 AND user_id = $3
         AND ($1 = 'admin' OR EXISTS (SELECT 1 FROM auth_members o WHERE o.company_id = $2 AND o.role = 'admin' AND o.user_id <> $3)) RETURNING user_id`, role, company, user)]);
      return rows!.length === 1;
    },
    /** False when they don't belong, or are the last admin. */
    async removeMember(company: string, user: string): Promise<boolean> {
      const [, rows] = await db.batch([lock(company), q(
        `DELETE FROM auth_members WHERE company_id = $1 AND user_id = $2
         AND EXISTS (SELECT 1 FROM auth_members o WHERE o.company_id = $1 AND o.role = 'admin' AND o.user_id <> $2) RETURNING user_id`, company, user)]);
      return rows!.length === 1;
    },
  };
}
export type Store = ReturnType<typeof store>;
