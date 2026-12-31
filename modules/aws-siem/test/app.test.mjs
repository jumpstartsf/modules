import { test } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { collect, detect, search, webhook } from "../src/app.mjs";
import { access } from "../src/access.mjs";
import { sign } from "../src/google.mjs";
import { expected, NOW, trail, world } from "./world.mjs";

const noTrail = { ...expected, aws: { ...expected.aws, trail: false } };
const MIN = 60_000;

// ---- GitHub ----------------------------------------------------------------------

function org(over = {}) {
  return {
    admins: ["leechen"], outside: [], apps: ["acme-jumpstart"], repos: [["web", true], ["api", true]], rules: { "acme/web": ["main"], "acme/api": ["main"] }, hook: { url: "https://old.example/" }, asked: [], delivered: null, ...over,
  };
}
function githubRoutes(o) {
  const api = "https://api.github.com";
  return {
    [`GET ${api}/orgs/acme/members?role=admin`]: () => o.admins.map((login) => ({ login })),
    [`GET ${api}/orgs/acme/outside_collaborators`]: () => o.outside.map((login) => ({ login })),
    [`GET ${api}/orgs/acme/installations?`]: () => ({ installations: o.apps.map((app_slug) => ({ app_slug })) }),
    [`GET ${api}/orgs/acme/repos`]: () => o.repos.map(([n, p]) => ({ name: n, full_name: `acme/${n}`, private: p, archived: false })),
    ...Object.fromEntries(o.repos.map(([n]) => [`GET ${api}/repos/acme/${n}/rulesets`, () => (o.rules[`acme/${n}`] ?? []).map((name) => ({ name, enforcement: "active" }))])),
  };
}
/** The client's GitHub access app, as github-access-app's set_webhook and read_security answer. */
const accessApp = (o) => ({
  ask: async (name, what = {}) => {
    o.asked.push(name);
    if (o.refuses) throw new Error(o.refuses);
    if (name === "read_security") return { token: "ghs_x" };
    const changed = what.replace === true || o.hook.url !== what.url;
    if (changed) o.hook = { url: what.url, secret: what.secret };
    return { url: what.url, changed, last_delivery: o.delivered, app: "acme-jumpstart" };
  },
});
const githubWorld = (o, secrets = { "github-webhook": { secret: "s3cret" } }) => world({ expected: noTrail, secrets, access: accessApp(o), routes: githubRoutes(o) });
const tick = async (w) => { await collect(w.deps); await w.deliver(detect); w.t += 5 * MIN; };

test("GitHub: the first reading is the baseline, except an owner nobody named", async () => {
  const o = org({ admins: ["leechen", "mallory"], outside: ["freelancer"] }), w = githubWorld(o);
  await tick(w);
  assert.deepEqual(w.sent.map((a) => a.title), ["mallory is a GitHub owner, and jumpstart.yaml doesn't say so"]);
  assert.equal(w.sent[0].account, "222222222222");
  assert.deepEqual(o.hook, { url: w.deps.webhookUrl, secret: "s3cret" }, "the app's webhook points here");
  await tick(w); await tick(w);
  assert.equal(w.sent.length, 1, "said once");
  o.admins = ["leechen"];
  await tick(w);
  assert.equal(w.sent[1].status, "resolved");
});

test("GitHub: a change nobody's webhook reported alerts on the second reading", async () => {
  const o = org(), w = githubWorld(o);
  await tick(w); await tick(w);
  o.repos[1][1] = false; o.apps.push("shady-app"); o.outside.push("freelancer");
  await tick(w);
  assert.equal(w.sent.length, 0, "waits one reading, so a webhook can say who");
  await tick(w);
  assert.deepEqual(w.sent.map((a) => a.rule).sort(), ["github-app", "github-collaborator", "github-repo-public"]);
  await tick(w); await tick(w);
  assert.equal(w.sent.length, 3);
});

test("GitHub: a change made and undone between readings isn't reported by the reading", async () => {
  const o = org(), w = githubWorld(o);
  await tick(w); await tick(w);
  o.repos[1][1] = false; await tick(w);
  o.repos[1][1] = true; await tick(w); await tick(w);
  assert.equal(w.sent.length, 0);
});

const deliver = (w, event, payload, secret = "s3cret") => {
  const body = JSON.stringify(payload);
  return webhook(w.deps, { requestContext: { http: { method: "POST" } }, headers: { "X-GitHub-Event": event, "X-GitHub-Delivery": `d${Math.random()}`, "X-Hub-Signature-256": `sha256=${createHmac("sha256", secret).update(body).digest("hex")}` }, body: Buffer.from(body).toString("base64"), isBase64Encoded: true });
};
const publicized = (login) => ({ action: "publicized", sender: { login }, repository: { name: "api", full_name: "acme/api" } });

test("GitHub: the webhook alerts at once, and the reading after it stays quiet", async () => {
  const o = org(), w = githubWorld(o);
  await tick(w); await tick(w);
  o.repos[1][1] = false;
  assert.equal((await deliver(w, "repository", publicized("ana-ruiz"))).statusCode, 202);
  await w.deliver(detect);
  assert.deepEqual(w.sent.map((a) => [a.rule, a.who]), [["github-repo-public", "ana@acme.com"]]);
  await tick(w); await tick(w); await tick(w);
  assert.equal(w.sent.length, 1);
});

test("GitHub: Terraform's own change never alerts, from the webhook or the reading", async () => {
  const o = org(), w = githubWorld(o);
  await tick(w); await tick(w);
  o.repos[1][1] = false;
  await deliver(w, "repository", publicized("acme-jumpstart[bot]"));
  await tick(w); await tick(w); await tick(w);
  assert.equal(w.sent.length, 0);
  o.repos[0][1] = false;
  await deliver(w, "repository", { ...publicized("other-app[bot]"), repository: { name: "web", full_name: "acme/web" } });
  await w.deliver(detect);
  assert.equal(w.sent.length, 1, "another app's change does");
});

test("GitHub: it makes the webhook's secret itself, and keeps it only once GitHub has it", async () => {
  const o = org({ refuses: "GitHub is down" }), secrets = {}, w = githubWorld(o, secrets);
  await tick(w);
  assert.deepEqual(secrets, {});
  assert.equal((await w.deps.store.get("#state", "github")).error, "GitHub is down");
  delete o.refuses;
  await tick(w);
  assert.match(secrets["github-webhook"].secret, /^[0-9a-f]{64}$/);
  assert.equal(o.hook.secret, secrets["github-webhook"].secret);
  assert.equal((await deliver(w, "ping", {}, o.hook.secret)).statusCode, 200);
  // Then it looks once an hour, and leaves the secret alone.
  o.asked = [];
  for (let i = 0; i < 13; i++) await tick(w);
  assert.equal(o.asked.filter((f) => f === "set_webhook").length, 1);
  assert.equal(o.hook.secret, secrets["github-webhook"].secret);
  const heard = async () => (await search(w.deps, { op: "status", requested_by: "lee@acme.com" })).sources.find((x) => x.id === "github").webhooks;
  assert.equal(await heard(), false);
  o.delivered = "2026-12-22T13:00:00Z";
  for (let i = 0; i < 12; i++) await tick(w);
  o.delivered = null; // GitHub forgets a delivery after three days
  for (let i = 0; i < 12; i++) await tick(w);
  assert.equal(await heard(), true);
});

test("the GitHub access app: signs in with its role, and says what is wrong", async () => {
  const at = { role: "arn:role", functions: { read_security: "arn:fn" } }, no = (name) => async () => { throw Object.assign(new Error("not authorized"), { name }); };
  const ok = { signIn: async (role) => `as ${role}`, invoke: async (...a) => ({ got: a }) };
  assert.deepEqual(await access(at, ok).ask("read_security"), { got: ["as arn:role", "arn:fn", {}] });
  for (const over of [{ signIn: no("AccessDenied") }, { invoke: no("AccessDeniedException") }, { invoke: no("ResourceNotFoundException") }]) await assert.rejects(access(at, { ...ok, ...over }).ask("read_security"), /doesn't let the SIEM in yet/);
  await assert.rejects(access(null, ok).ask("read_security"), /doesn't let the SIEM in yet/);
  await assert.rejects(access(at, { ...ok, invoke: async () => ({ refused: "no such thing" }) }).ask("read_security"), /refused: no such thing/);
  await assert.rejects(access(at, { ...ok, invoke: no("TimeoutError") }).ask("read_security"), /failed: not authorized/);
});

test("the webhook keeps nothing that GitHub didn't sign", async () => {
  const w = githubWorld(org()), post = { requestContext: { http: { method: "POST" } } };
  assert.equal((await deliver(w, "repository", publicized("x"), "wrong")).statusCode, 401);
  assert.equal((await webhook(w.deps, { ...post, headers: {}, body: "{}" })).statusCode, 401);
  assert.equal((await webhook(w.deps, { requestContext: { http: { method: "GET" } }, headers: {} })).statusCode, 405);
  assert.equal((await webhook(world().deps, { ...post, headers: { "x-hub-signature-256": `sha256=${"0".repeat(64)}` }, body: "{}" })).statusCode, 401, "not connected yet");
  assert.equal(w.objects.size, 0);
  assert.equal((await deliver(w, "ping", {})).statusCode, 200);
});

// ---- Google and Cloudflare ----------------------------------------------------------

const cfRecord = (id, time) => ({ id, action: { type: "update", result: "success", time }, actor: { context: "dash", email: "ana@acme.com" }, raw: { method: "PATCH", uri: "/client/v4/zones/z/settings/ssl", status_code: 200 }, resource: { type: "zone_setting" }, zone: { name: "acme.com" } });

test("Cloudflare: overlapping reads keep each record once, late ones included", async () => {
  let page = [cfRecord("a", "2026-12-22T11:55:00Z"), cfRecord("b", "2026-12-22T11:58:00Z")];
  const w = world({ expected: noTrail, secrets: { cloudflare: { token: "t", account_id: "0123abcd" } }, routes: { "GET https://api.cloudflare.com/client/v4/accounts/0123abcd/logs/audit": (url) => ({ result: page, result_info: { cursor: new URL(url).searchParams.get("cursor") ? "" : "next" } }) } });
  await tick(w);
  page = [cfRecord("late", "2026-12-22T11:54:00Z"), ...page, cfRecord("c", "2026-12-22T12:04:00Z")];
  await tick(w);
  const kept = [...w.objects.values()].flatMap((o) => o.records.map((r) => r.id));
  assert.deepEqual([...new Set(kept)].sort(), ["a", "b", "c", "late"]);
  const since = w.calls.map((c) => new URL(c.path.slice(4)).searchParams.get("since"));
  assert.equal(since[0], "2026-12-15T12:00:00.000Z", "a week back the first time");
  assert.equal(since.at(-1), "2026-12-22T11:43:00.000Z", "15 minutes before the newest record after that");
  assert.equal(w.sent.length, 1, "the same setting changed by the same path within the hour: one alert");
});

test("Google: no key, one narrow scope, and both reports", async () => {
  const seen = {};
  const w = world({
    expected: noTrail,
    secrets: { google: { audience: "//iam.googleapis.com/projects/1/locations/global/workloadIdentityPools/p/providers/aws", service_account: "siem@acme-terraform.iam.gserviceaccount.com", admin: "terraform@acme.com" } },
    routes: {
      "POST https://sts.googleapis.com/v1/token": (u, i) => { seen.sts = JSON.parse(i.body); return { access_token: "fed" }; },
      "POST https://iamcredentials.googleapis.com/": (u, i) => { seen.claims = JSON.parse(JSON.parse(i.body).payload); return { signedJwt: "a.b.c" }; },
      "POST https://oauth2.googleapis.com/token": { access_token: "goog" },
      "GET https://admin.googleapis.com/": (url) => ({ items: [{ id: { time: "2026-12-22T11:50:00Z", uniqueQualifier: url.includes("/login") ? "1" : "2", applicationName: url.includes("/login") ? "login" : "admin" }, actor: { email: "pat@acme.com" }, events: [{ name: url.includes("/login") ? "login_success" : "AUTHORIZE_API_CLIENT_ACCESS", parameters: [] }] }] }),
    },
  });
  await tick(w); await tick(w);
  assert.equal(seen.claims.scope, "https://www.googleapis.com/auth/admin.reports.audit.readonly");
  assert.equal(seen.claims.sub, "terraform@acme.com");
  const proof = JSON.parse(decodeURIComponent(seen.sts.subjectToken));
  assert.ok(proof.headers.some((h) => h.key === "x-goog-cloud-target-resource") && proof.headers.some((h) => h.key === "Authorization"));
  assert.deepEqual(w.sent.map((a) => a.rule), ["google-delegation"]);
  assert.equal([...w.objects.values()].flatMap((o) => o.records).length, 2);
});

test("AWS signature matches AWS's published example (get-vanilla-query-order-key-case)", () => {
  const creds = { accessKeyId: "AKIDEXAMPLE", secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY" };
  const h = sign({ method: "GET", host: "example.amazonaws.com", query: "Param1=value1&Param2=value2", headers: {}, region: "us-east-1", service: "service", creds, now: Date.parse("2015-08-30T12:36:00Z") });
  assert.match(h.Authorization, /Signature=b97d918cfa904a5beff61c982a1b6f458b799221646efd99d3219ec94cdf2500$/);
});

// ---- Sources that stop -------------------------------------------------------------------

test("a source that stops for an hour alerts once, and says when it's back", async () => {
  let ok = true;
  const w = world({ expected: noTrail, secrets: { cloudflare: { token: "t", account_id: "0123abcd" } }, routes: { "GET https://api.cloudflare.com/": () => (ok ? { result: [] } : new Response("{}", { status: 403 })) } });
  await tick(w);
  ok = false;
  for (let i = 0; i < 12; i++) await tick(w);
  assert.equal(w.sent.length, 0, "not yet an hour");
  await tick(w); await tick(w);
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].detail, /needs Audit Logs Read/);
  ok = true;
  await tick(w);
  assert.deepEqual(w.sent.map((a) => a.status), ["open", "resolved"]);
});

test("a source that was never connected, or never worked, doesn't alert", async () => {
  const w = world({ expected: noTrail, secrets: { cloudflare: { token: "bad", account_id: "0123abcd" } }, routes: { "GET https://api.cloudflare.com/": () => new Response("{}", { status: 403 }) } });
  for (let i = 0; i < 20; i++) await tick(w);
  assert.equal(w.sent.length, 0);
  const s = await search(w.deps, { op: "status", requested_by: "ana@acme.com" });
  assert.deepEqual(s.sources.map((x) => [x.id, x.connected, !!x.error]), [["aws", false, false], ["github", false, true], ["google", false, false], ["cloudflare", false, true]]);
});

test("CloudTrail going silent alerts after three hours", async () => {
  const w = world();
  await tick(w);
  w.objects.set("AWSLogs/o-1/333333333333/CloudTrail/us-west-2/2026/12/22/x.json.gz", { Records: [trail("RunInstances", { source: "ec2" })] });
  await w.deliver(detect);
  w.t += 3 * 60 * MIN; await tick(w); await tick(w);
  assert.deepEqual(w.sent.map((a) => a.key), ["source-quiet|aws"]);
  w.objects.set("AWSLogs/o-1/333333333333/CloudTrail/us-west-2/2026/12/22/y.json.gz", { Records: [] });
  await w.deliver(detect); await tick(w);
  assert.equal(w.sent.at(-1).status, "resolved");
});

// ---- Detector ------------------------------------------------------------------------------

test("the same file delivered twice alerts once; digests are skipped", async () => {
  const w = world(), k = "AWSLogs/o-1/333333333333/CloudTrail/us-west-2/2026/12/22/x.json.gz";
  w.objects.set(k, { Records: [trail("StopLogging", { source: "cloudtrail", requestParameters: { name: "aws-mgmt-org-trail" } })] });
  w.objects.set("AWSLogs/o-1/333333333333/CloudTrail-Digest/us-west-2/2026/12/22/x.json.gz", undefined);
  await w.deliver(detect);
  w.delivered = undefined;
  await w.deliver(detect);
  assert.equal(w.sent.length, 1);
  assert.equal(w.sent[0].title, "Ana Ruiz changed a security control in AWS");
});

test("an alert that can't be sent is tried again, not lost", async () => {
  const w = world(), k = "AWSLogs/o-1/3/CloudTrail/r/2026/12/22/x.json.gz";
  w.objects.set(k, { Records: [trail("StopLogging", { source: "cloudtrail" })] });
  const send = w.deps.bus.send;
  w.deps.bus.send = async () => { throw new Error("down"); };
  await assert.rejects(w.deliver(detect));
  w.deps.bus.send = send; w.delivered = undefined;
  await w.deliver(detect);
  assert.equal(w.sent.length, 1);
});

// ---- Person search ---------------------------------------------------------------------------

async function busy(over) {
  const w = world(over);
  w.objects.set("AWSLogs/o-1/3/CloudTrail/r/2026/12/22/x.json.gz", { Records: [trail("RunInstances", { source: "ec2" }), trail("ListBuckets", { source: "s3", readOnly: true }), trail("RunInstances", { source: "ec2", session: "pat@acme.com" })] });
  w.objects.set("siem/github/1.json.gz", { source: "github", kind: "webhook", records: [{ event: "deploy_key", delivery: "d9", received_at: "2026-12-22T11:59:00Z", payload: { action: "created", sender: { login: "ana-ruiz" }, key: { title: "ci" }, repository: { full_name: "acme/web" } } }] });
  await w.deliver(detect);
  return w;
}

test("person search joins systems, newest first, and records itself", async () => {
  const w = await busy();
  const r = await search(w.deps, { op: "search", person: "Ana@acme.com ", requested_by: "Lee@acme.com" });
  assert.equal(r.name, "Ana Ruiz");
  assert.deepEqual(r.events.map((e) => [e.system, e.what]), [["github", "Deploy key created"], ["aws", "ec2: run instances"], ["aws", "s3: list buckets"]]);
  const record = [...w.objects].find(([k]) => k.startsWith("siem/search/"));
  assert.deepEqual([record[1].records[0].by, record[1].records[0].person], ["lee@acme.com", "ana@acme.com"]);
  const s = await search(w.deps, { op: "status", requested_by: "lee@acme.com" });
  assert.equal(s.can_search, true);
  assert.equal(s.searches.length, 1);
  assert.equal(s.people.length, 3);
});

test("only searchers may search; staff only when the client allows it", async () => {
  const w = await busy();
  const ask = (deps, by, staff) => search(deps, { op: "search", person: "ana@acme.com", requested_by: by, staff });
  assert.equal((await ask(w.deps, "ana@acme.com")).code, 403);
  assert.equal((await ask(w.deps, "sam@jumpstart.example", true)).code, 403);
  const open = { ...w.deps, expected: { ...expected, staff_search: true } };
  assert.equal((await ask(open, "sam@jumpstart.example", true)).events.length, 3);
  assert.equal((await ask(open, "ana@acme.com")).code, 403);
  assert.equal((await ask({ ...w.deps, expected: { ...expected, person_search: false } }, "lee@acme.com")).code, 403);
  const s = await search(w.deps, { op: "status", requested_by: "ana@acme.com" });
  assert.deepEqual([s.can_search, s.people, s.searches], [false, [], []]);
});

test("the table's own rows can't be searched for", async () => {
  const w = await busy();
  for (const person of ["#state", "#searches", "", "a b@c", "x@y#z"]) assert.equal((await search(w.deps, { op: "search", person, requested_by: "lee@acme.com" })).code, 400, person);
  assert.equal((await search(w.deps, { op: "search", person: "ana@acme.com", from: "nope", requested_by: "lee@acme.com" })).code, 400);
  assert.equal((await search(w.deps, { op: "drop", requested_by: "lee@acme.com" })).code, 400);
  assert.equal([...w.objects.keys()].filter((k) => k.startsWith("siem/search/")).length, 0);
});

test("person search off keeps no rows about people", async () => {
  const w = await busy({ expected: { ...expected, person_search: false } });
  assert.deepEqual([...w.table.values()].filter((i) => !i.pk.startsWith("#")), []);
});
