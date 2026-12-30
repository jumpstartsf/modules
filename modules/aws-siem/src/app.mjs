// The SIEM's four functions: collect, detect, webhook and search. deps is how
// they reach the outside (aws.mjs):
//   store    the DynamoDB table: get, put, query
//   archive  the locked S3 bucket: read, write
//   secrets  the SSM parameters: get(name), or null when nobody set it, and put
//   access   the client's GitHub access app: ask(function, what)
//   bus      EventBridge: send(detail)
import { createHmac, timingSafeEqual } from "node:crypto";
import * as github from "./github.mjs";
import * as google from "./google.mjs";
import * as cloudflare from "./cloudflare.mjs";
import { normalize, rows } from "./normalize.mjs";
import { evaluate, personName, quietAlert } from "./rules.mjs";

const HOUR = 3600 * 1000;
const iso = (ms) => new Date(ms).toISOString();
const epoch = (ms) => Math.floor(ms / 1000);

// Partitions of the table that aren't a person.
const STATE = "#state", ALERTS = "#alerts", SEARCHES = "#searches";

// ---- Alerts ----------------------------------------------------------------------

/** The same key within an hour is the same news: S3 and GitHub both repeat themselves. */
const REPEAT_MS = HOUR;

async function send(deps, alerts) {
  for (const a of alerts) {
    const sk = `${a.status}|${a.key}`, before = await deps.store.get(ALERTS, sk);
    if (before && deps.now() - Date.parse(before.at) < REPEAT_MS) continue;
    // Sent first, noted after, so an alert is never lost.
    await deps.bus.send({ ...a, account: deps.account });
    await deps.store.put([{ pk: ALERTS, sk, at: iso(deps.now()), expires: epoch(deps.now() + 24 * HOUR) }]);
  }
}

// ---- Collector (every 5 minutes) ----------------------------------------------------

const SOURCES = { github, google, cloudflare };
/** How long a source may fail before someone hears about it. */
const QUIET_MS = HOUR;
/** CloudTrail writes a file every few minutes as long as anything runs in the org. */
const AWS_QUIET_MS = 3 * HOUR;

export async function collect(deps) {
  const { expected, now } = deps;
  for (const [name, source] of Object.entries(SOURCES)) {
    const was = (await deps.store.get(STATE, name)) ?? { pk: STATE, sk: name };
    let next;
    try {
      // GitHub needs none of its own: the client's GitHub access app lets this in.
      const secret = name === "github" ? expected.github.org : await deps.secrets.get(name);
      if (!secret) {
        // Never connected: nothing to say. Connected before: someone removed it.
        if (!was.connected) continue;
        throw new Error("Its connection settings are gone from Parameter Store");
      }
      const r = await source.collect({ secret, state: was.data ?? {}, expected, now: now(), fetch: deps.fetch, webhookUrl: deps.webhookUrl, access: deps.access, secrets: deps.secrets, creds: deps.creds, region: deps.region });
      if (r.records.length) await deps.archive.write(name, r.kind, r.records, now());
      if (was.alerted) await send(deps, [quietAlert(name, { at: iso(now()), status: "resolved" })]);
      next = { ...was, connected: true, ok_at: iso(now()), checked_at: iso(now()), error: null, error_since: null, alerted: false, data: r.state };
    } catch (e) {
      console.error(JSON.stringify({ source: name, error: String(e?.message ?? e) }));
      const since = was.error_since ?? iso(now());
      const quiet = was.connected && now() - Date.parse(since) >= QUIET_MS;
      if (quiet && !was.alerted) await send(deps, [quietAlert(name, { at: iso(now()), error: String(e?.message ?? e) })]);
      next = { ...was, checked_at: iso(now()), error: String(e?.message ?? e).slice(0, 500), error_since: since, alerted: was.alerted || quiet };
    }
    await deps.store.put([next]);
  }
  if (expected.aws.trail) await checkAws(deps);
}

/** CloudTrail arrives by itself, so silence is the only sign it stopped. */
async function checkAws(deps) {
  const t = deps.now(), was = await deps.store.get(STATE, "aws");
  // The first run starts the clock.
  if (!was) return deps.store.put([{ pk: STATE, sk: "aws", since: iso(t) }]);
  const quiet = t - Date.parse(was.ok_at ?? was.since) >= AWS_QUIET_MS;
  if (quiet === !!was.alerted) return;
  await send(deps, [quietAlert("aws", { at: iso(t), error: `No CloudTrail file has arrived since ${was.ok_at ?? was.since}.`, status: quiet ? "open" : "resolved" })]);
  await deps.store.put([{ ...was, alerted: quiet }]);
}

// ---- Detector (each new object in the archive) ------------------------------------------

/** What jumpstart.yaml expects, and the client's own GitHub app: its changes are Terraform's. */
async function expecting(deps, key) {
  const app = key.startsWith("siem/github/") ? (await deps.store.get(STATE, "github"))?.data?.app : null, { expected } = deps;
  return app ? { ...expected, github: { ...expected.github, trusted_apps: [...expected.github.trusted_apps, app] } } : expected;
}

export async function detect(deps, event) {
  for (const r of event.Records ?? []) {
    const key = decodeURIComponent(r.s3.object.key.replace(/\+/g, " "));
    // Digests hold no events, and searches are the SIEM's own record.
    if (/\/CloudTrail-Digest\//.test(key) || !key.endsWith(".json.gz") || key.startsWith("siem/search/")) continue;
    const body = await deps.archive.read(r.s3.bucket.name, key);
    const expected = await expecting(deps, key);
    const events = normalize(body, expected);
    const { alerts, settled } = evaluate(events, expected, deps.now());
    // Alerts first: they matter more than search.
    await send(deps, alerts);
    if (settled.length) await deps.store.put([...new Set(settled)].map((k) => ({ pk: ALERTS, sk: `open|${k}`, at: iso(deps.now()), expires: epoch(deps.now() + 24 * HOUR) })));
    if (deps.expected.person_search) await deps.store.put(rows(events, deps.keepDays));
    if (key.startsWith("AWSLogs/")) {
      const was = (await deps.store.get(STATE, "aws")) ?? { pk: STATE, sk: "aws", since: iso(deps.now()) };
      if (!was.ok_at || deps.now() - Date.parse(was.ok_at) > 60_000) await deps.store.put([{ ...was, ok_at: iso(deps.now()) }]);
    }
  }
}

// ---- Webhook receiver (GitHub, over a public URL) ------------------------------------------

export function signed(secret, body, header) {
  const want = Buffer.from(`sha256=${createHmac("sha256", secret).update(body).digest("hex")}`), got = Buffer.from(String(header ?? ""));
  return want.length === got.length && timingSafeEqual(want, got);
}

export async function webhook(deps, event) {
  const h = Object.fromEntries(Object.entries(event.headers ?? {}).map(([k, v]) => [k.toLowerCase(), v]));
  const answer = (statusCode, text = "") => ({ statusCode, headers: { "content-type": "text/plain" }, body: text });
  if (event.requestContext?.http?.method !== "POST") return answer(405);
  // Anyone can call this URL, so nothing unsigned is read or kept.
  if (!/^sha256=[0-9a-f]{64}$/.test(h["x-hub-signature-256"] ?? "")) return answer(401);
  const secret = await deps.secrets.get("github-webhook");
  const body = Buffer.from(event.body ?? "", event.isBase64Encoded ? "base64" : "utf8");
  if (!secret?.secret || !signed(secret.secret, body, h["x-hub-signature-256"])) return answer(401);
  if (h["x-github-event"] === "ping") return answer(200, "pong");
  await deps.archive.write("github", "webhook", [{ event: h["x-github-event"], delivery: h["x-github-delivery"], received_at: iso(deps.now()), payload: JSON.parse(body.toString("utf8")) }], deps.now());
  return answer(202);
}

// ---- Person search (Jumpstart's API) --------------------------------------------------------

const EMAIL = /^[^@\s]{1,64}@[^@\s]{1,190}$/;
const PERSON = /^(aws-root|(aws|github):[A-Za-z0-9._@+=,-]{1,100}|[^@\s#]{1,64}@[^@\s#]{1,190})$/;
const PAGE = 200;

/** Whether this person may search. The app has checked who they are; this decides what they may do. */
export const maySearch = (expected, email, staff) => expected.person_search && (expected.searchers.includes(email) || (staff === true && expected.staff_search));

export async function search(deps, req) {
  const { expected } = deps;
  const by = String(req?.requested_by ?? "").toLowerCase(), staff = req?.staff === true;
  if (!EMAIL.test(by)) return { error: "requested_by must be the email of the person asking", code: 400 };
  const allowed = maySearch(expected, by, staff);

  if (req.op === "status") {
    const state = Object.fromEntries((await deps.store.query(STATE, {})).items.map((s) => [s.sk, s]));
    const source = (id, connected) => ({ id, connected, ok_at: state[id]?.ok_at ?? null, error: state[id]?.error ?? null, ...(id === "github" ? { webhooks: !!state.github?.data?.heard } : {}) });
    return {
      client: expected.client, account: deps.account, region: deps.region, webhook_url: deps.webhookUrl, collector_role: deps.collectorRole,
      github_org: expected.github.org, cloudflare_account: expected.cloudflare.account_id, google_admin: expected.google.terraform_admin,
      sources: [source("aws", expected.aws.trail && !!state.aws?.ok_at), ...Object.keys(SOURCES).map((id) => source(id, !!state[id]?.connected))],
      trail: expected.aws.trail,
      person_search: expected.person_search, can_search: allowed, searchers: expected.searchers, staff_search: expected.staff_search,
      people: allowed ? Object.entries(expected.people).map(([email, p]) => ({ email, name: p.name, status: p.status })) : [],
      searches: allowed ? (await deps.store.query(SEARCHES, { limit: 20 })).items.map(({ at, by: who, person, from, to }) => ({ at, by: who, person, from, to })) : [],
    };
  }

  if (req.op !== "search") return { error: "Unknown op", code: 400 };
  if (!expected.person_search) return { error: "Person search is off: siem.person_search in jumpstart.yaml", code: 403 };
  if (!allowed) return { error: `${by} isn't in a team under siem.searchers in jumpstart.yaml`, code: 403 };
  const person = String(req.person ?? "").trim().toLowerCase();
  if (!PERSON.test(person)) return { error: "Search for a work email, aws-root, aws:<IAM user> or github:<login>", code: 400 };
  const to = req.to ? Date.parse(req.to) : deps.now(), from = req.from ? Date.parse(req.from) : to - 7 * 24 * HOUR;
  if (!(from < to)) return { error: "from must be a date before to", code: 400 };

  // Every search is recorded before anything is returned.
  if (!req.next) {
    const record = { at: iso(deps.now()), by, staff, person, from: iso(from), to: iso(to) };
    await deps.archive.write("search", "record", [record], deps.now());
    await deps.store.put([{ pk: SEARCHES, sk: `${record.at}#${by}`, ...record, expires: epoch(deps.now() + deps.keepDays * 24 * HOUR) }]);
  }
  const page = await deps.store.query(person, { from: iso(from), to: iso(to), limit: PAGE, next: typeof req.next === "string" ? req.next : undefined });
  return {
    person, name: personName(person, expected), from: iso(from), to: iso(to), next: page.next ?? null,
    events: page.items.map(({ at, system, action, what, target, place, ip, ok, read, actor }) => ({ at, system, action, what, target, place, ip, ok, read, actor })),
  };
}
