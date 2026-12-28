// The two databases it runs on. The SQL (store.ts) is the same for both:
// numbered parameters, text and whole numbers only.
export interface Statement { sql: string; args: unknown[] }
export type Row = Record<string, unknown>;

export interface Database {
  query(s: Statement): Promise<Row[]>;
  /** All or nothing, in order. */
  batch(list: Statement[]): Promise<Row[][]>;
  /** Runs each step that hasn't run in this database yet. Safe when several copies of the app start together. */
  migrate(steps: string[][]): Promise<void>;
}

const VERSIONS = "CREATE TABLE IF NOT EXISTS auth_versions (version INTEGER PRIMARY KEY)";

interface PgClient { query(sql: string, args?: unknown[]): Promise<{ rows: Row[] }> }
/** The parts of a `pg` Pool this uses. */
export interface PgPool extends PgClient { connect(): Promise<PgClient & { release(error?: boolean): void }> }

/** Postgres, through your app's own `pg` Pool. */
export function postgres(pool: PgPool): Database {
  async function transaction<T>(work: (c: PgClient) => Promise<T>): Promise<T> {
    const client = await pool.connect();
    let broken = false;
    try {
      await client.query("BEGIN");
      const out = await work(client);
      await client.query("COMMIT");
      return out;
    } catch (e) {
      await client.query("ROLLBACK").catch(() => { broken = true; });
      throw e;
    } finally {
      client.release(broken);
    }
  }
  return {
    query: async ({ sql, args }) => (await pool.query(sql, args)).rows,
    batch: (list) => transaction(async (c) => {
      const out: Row[][] = [];
      for (const { sql, args } of list) out.push((await c.query(sql, args)).rows);
      return out;
    }),
    migrate: (steps) => transaction(async (c) => {
      await c.query("SELECT pg_advisory_xact_lock(7205759403)");
      await c.query(VERSIONS);
      const done = (await c.query("SELECT version FROM auth_versions")).rows.length;
      for (const [i, step] of steps.entries()) {
        if (i < done) continue;
        for (const sql of step) await c.query(sql);
        await c.query("INSERT INTO auth_versions (version) VALUES ($1)", [i + 1]);
      }
    }),
  };
}

interface D1Statement { bind(...args: unknown[]): D1Statement; all(): Promise<{ results: unknown[] }> }
/** The parts of a D1 binding this uses. */
export interface D1 { prepare(sql: string): D1Statement; batch(list: D1Statement[]): Promise<{ results: unknown[] }[]> }

/** Cloudflare D1, for an app on Workers or Pages. */
export function d1(binding: D1): Database {
  const prepare = ({ sql, args }: Statement) => binding.prepare(sql.replace(/\$(\d+)/g, "?$1")).bind(...args);
  return {
    query: async (s) => (await prepare(s).all()).results as Row[],
    batch: async (list) => (await binding.batch(list.map(prepare))).map((r) => r.results as Row[]),
    migrate: async (steps) => {
      await binding.prepare(VERSIONS).bind().all();
      const versions = async () => (await binding.prepare("SELECT version FROM auth_versions").bind().all()).results.length;
      for (let i = await versions(); i < steps.length; i++) {
        const step = [...steps[i]!.map((sql) => ({ sql, args: [] })), { sql: "INSERT INTO auth_versions (version) VALUES ($1)", args: [i + 1] }];
        // Another copy of the app may have run this step in the meantime.
        await binding.batch(step.map(prepare)).catch(async (e) => { if ((await versions()) <= i) throw e; });
      }
    },
  };
}
