import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fromAws, fromCloudflare, fromGithubState, fromGithubWebhook, fromGoogle, rows } from "../src/normalize.mjs";
import { evaluate, RULES } from "../src/rules.mjs";
import { expected, NOW, trail } from "./world.mjs";

const at = "2026-12-22T11:58:00Z";
const judge = (events, x = expected) => evaluate([].concat(events), x, NOW);
const names = (events, x) => judge(events, x).alerts.map((a) => `${a.rule}:${a.severity}`);
const aws = (...a) => fromAws(trail(...a));
const ci = { role: "aws-security-terraform-apply-role", session: "GitHubActions" };

test("root sign-in", () => {
  const root = (result) => aws("ConsoleLogin", { source: "signin", userIdentity: { type: "Root", accountId: "333333333333" }, responseElements: { ConsoleLogin: result }, additionalEventData: { MFAUsed: "No" } });
  const [a] = judge(root("Success")).alerts;
  assert.equal(a.rule, "aws-root-signin");
  assert.equal(a.severity, "critical");
  assert.equal(a.who, "aws-root");
  assert.match(a.detail, /without MFA/);
  assert.deepEqual(names(root("Failure")), []);
  assert.deepEqual(names(aws("ConsoleLogin", { source: "signin", responseElements: { ConsoleLogin: "Success" } })), [], "a person signing in is not news");
  assert.deepEqual(names(aws("AssumeRoot", { source: "sts", requestParameters: { targetPrincipal: "444444444444" } })), ["aws-root-signin:critical"]);
});

test("tampering with the logs, GuardDuty, SCPs or the SIEM itself", () => {
  assert.deepEqual(names(aws("StopLogging", { source: "cloudtrail" })), ["aws-tampering:critical"]);
  assert.deepEqual(names(aws("StopLogging", { source: "cloudtrail", errorCode: "AccessDenied" })), ["aws-tampering:warning"], "refused by the SCP: still worth knowing");
  assert.deepEqual(names(aws("DetachPolicy", { source: "organizations" })), ["aws-tampering:critical"]);
  assert.deepEqual(names(aws("PutBucketPolicy", { source: "s3", requestParameters: { bucketName: "aws-security-archive-logs-222222222222-s3" } })), ["aws-tampering:critical"]);
  assert.deepEqual(names(aws("PutBucketPolicy", { source: "s3", requestParameters: { bucketName: "acme-uploads" } })), []);
  assert.deepEqual(names(aws("UpdateFunctionCode20150331v2", { source: "lambda", requestParameters: { functionName: "aws-security-siem-detect-fn" } })), ["aws-tampering:critical"]);
  assert.deepEqual(names(aws("UpdateFunctionCode20150331v2", { source: "lambda", requestParameters: { functionName: "arn:aws:lambda:us-west-2:222222222222:function:aws-security-siem-detect-fn" } })), ["aws-tampering:critical"]);
  assert.deepEqual(names(aws("UpdateFunctionCode20150331v2", { source: "lambda", requestParameters: { functionName: "resize-images" } })), []);
  assert.deepEqual(names(aws("DeleteParameter", { source: "ssm", requestParameters: { name: "/jumpstart/siem/github" } })), ["aws-tampering:critical"]);
  for (const who of [ci, { role: "stacksets-exec-0123", session: "x" }, { userIdentity: { type: "AWSService", invokedBy: "guardduty.amazonaws.com" } }]) {
    assert.deepEqual(names(aws("UpdateDetector", { source: "guardduty", ...who })), [], "Terraform and AWS stay quiet");
  }
  assert.deepEqual(names(aws("UpdateDetector", { source: "guardduty", role: "my-aws-security-terraform-apply-role", session: "x" })), ["aws-tampering:critical"], "a lookalike role name doesn't count as CI");
});

test("long-lived keys and the built-in admin role", () => {
  assert.deepEqual(names(aws("CreateAccessKey", { requestParameters: { userName: "bot" } })), ["aws-iam-key:critical"]);
  assert.deepEqual(names(aws("CreateAccessKey", { errorCode: "AccessDenied" })), []);
  const role = { source: "sts", requestParameters: { roleArn: "arn:aws:iam::444444444444:role/OrganizationAccountAccessRole" } };
  assert.deepEqual(names(aws("AssumeRole", role)), ["aws-org-access-role:warning"]);
  assert.deepEqual(names(aws("AssumeRole", { ...role, ...ci })), []);
});

const hook = (event, action, login, more = {}) => fromGithubWebhook({ event, delivery: "d1", received_at: at, payload: { action, sender: { login }, organization: { login: "acme" }, repository: { name: "web", full_name: "acme/web" }, ...more } }, expected);
const state = (change, target, place = "acme") => fromGithubState({ id: "s1", at, change, target, place });

test("GitHub", () => {
  const [a] = judge(hook("repository", "publicized", "ana-ruiz")).alerts;
  assert.equal(a.rule, "github-repo-public");
  assert.equal(a.who, "ana@acme.com", "the login is matched to the person");
  assert.match(a.detail, /Ana Ruiz made it public/);
  assert.equal(a.key, judge(state("repo_public", "web", "acme/web")).alerts[0].key, "seen by webhook and by reading: one alert");
  assert.deepEqual(names(state("owner_added", "mallory")), ["github-owner:critical"]);
  assert.deepEqual(names(state("owner_added", "LeeChen")), [], "an owner in jumpstart.yaml, whatever the case");
  assert.equal(judge(state("owner_removed", "mallory")).alerts[0].status, "resolved");
  assert.deepEqual(names(state("app_added", "some-app")), ["github-app:warning"]);
  assert.deepEqual(names(state("app_added", "renovate")), []);
  assert.deepEqual(names(state("collaborator_added", "freelancer")), ["github-collaborator:warning"]);
  const rule = (enforcement) => ({ repository_ruleset: { name: "main", enforcement } });
  assert.deepEqual(names(hook("repository_ruleset", "deleted", "ana-ruiz", rule("active"))), ["github-ruleset:critical"]);
  assert.deepEqual(names(hook("repository_ruleset", "edited", "ana-ruiz", rule("disabled"))), ["github-ruleset:critical"]);
  assert.deepEqual(names(hook("repository_ruleset", "edited", "ana-ruiz", rule("active"))), ["github-ruleset:warning"]);
});

test("Terraform's own GitHub changes stay quiet, and settle the collector's reading of them", () => {
  const r = judge(hook("repository_ruleset", "deleted", "acme-terraform[bot]", { repository_ruleset: { name: "main", enforcement: "active" } }));
  assert.deepEqual(r.alerts, []);
  assert.deepEqual(r.settled, [judge(state("ruleset_weakened", "main", "acme/web")).alerts[0].key]);
  assert.equal(judge(hook("repository", "publicized", "acme-terraform")).alerts.length, 1, "a person can't pass for the app");
});

const g = (app, name, parameters = [], email = "ana@acme.com") => fromGoogle({ id: { time: at, uniqueQualifier: "1", applicationName: app }, actor: { email }, ipAddress: "203.0.113.9", events: [{ name, parameters }] });
const user = (email) => ({ name: "USER_EMAIL", value: email });

test("Google", () => {
  const role = [{ name: "ROLE_NAME", value: "_SEED_ADMIN_ROLE" }, user("pat@acme.com")];
  assert.deepEqual(names(g("admin", "ASSIGN_ROLE", role)), ["google-super-admin:critical"]);
  assert.deepEqual(names(g("admin", "GRANT_ADMIN_PRIVILEGE", [user("pat@acme.com")])), ["google-super-admin:critical"]);
  assert.deepEqual(names(g("admin", "ASSIGN_ROLE", role, "terraform@acme.com")), []);
  assert.deepEqual(names(g("admin", "ASSIGN_ROLE", role), { ...expected, google: { ...expected.google, super_admins: ["pat@acme.com"] } }), [], "granted in jumpstart.yaml");
  assert.deepEqual(names(g("admin", "ASSIGN_ROLE", [{ name: "ROLE_NAME", value: "_HELP_DESK_ADMIN_ROLE" }, user("pat@acme.com")])), []);
  const [d] = judge(g("admin", "AUTHORIZE_API_CLIENT_ACCESS", [{ name: "API_CLIENT_NAME", value: "1234" }, { name: "API_SCOPES", multiValue: ["https://mail.google.com/"] }])).alerts;
  assert.equal(d.rule, "google-delegation");
  assert.match(d.detail, /Ana Ruiz gave .* 1234, for https:\/\/mail\.google\.com\//);
  assert.deepEqual(names(g("login", "suspicious_login", [{ name: "affected_email_address", value: "pat@acme.com" }])), ["google-signin:warning"]);
  assert.deepEqual(names(g("login", "account_disabled_hijacked")), ["google-signin:critical"]);
  assert.deepEqual(names(g("login", "2sv_disable")), ["google-2sv-off:warning"]);
  assert.deepEqual(names(g("login", "login_success")), []);
});

const cf = (over = {}) => fromCloudflare({
  id: "c1", account: { id: "0123abcd" }, action: { type: "create", result: "success", time: at, description: "" }, actor: { context: "dash", email: "Ana@acme.com", ip_address: "203.0.113.9", type: "user" },
  raw: { method: "POST", uri: "/client/v4/zones/z1/dns_records", status_code: 200 }, resource: { id: "r1", type: "dns_record", product: "dns" }, zone: { id: "z1", name: "acme.com" }, ...over,
});

test("Cloudflare", () => {
  assert.deepEqual(names(cf()), ["cloudflare-setting:warning"]);
  assert.equal(judge(cf()).alerts[0].who, "ana@acme.com");
  const token = { context: "api_token", email: "ana@acme.com", token_name: "acme terraform", type: "user" };
  assert.deepEqual(names(cf({ actor: token })), [], "Terraform's token");
  assert.equal(cf({ actor: token }).who, null, "a token's use isn't its owner's activity");
  assert.deepEqual(names(cf({ actor: token, raw: { method: "POST", uri: "/client/v4/accounts/0123abcd/tokens", status_code: 200 }, resource: { id: "t2" } })), ["cloudflare-credential:critical"], "a new token always counts");
  assert.deepEqual(names(cf({ raw: { method: "POST", uri: "/client/v4/accounts/0123abcd/members", status_code: 200 }, resource: { id: "m1", type: "member" } })), ["cloudflare-credential:critical"]);
  assert.deepEqual(names(cf({ action: { type: "create", result: "failure", time: at } })), []);
  assert.deepEqual(names(cf({ raw: { method: "GET", uri: "/client/v4/zones/z1/dns_records", status_code: 200 }, action: { type: "view", result: "success", time: at } })), []);
});

test("history from the first connect doesn't alert", () => {
  assert.deepEqual(judge({ ...cf(), at: "2026-12-18T00:00:00.000Z" }).alerts, []);
});

test("every rule says what to do next, and the docs list every rule", () => {
  const docs = readFileSync(new URL("../../../docs/siem.md", import.meta.url), "utf8");
  for (const [id, r] of Object.entries(RULES)) {
    assert.ok(r.next.length > 20, id);
    assert.ok(docs.includes(`\`${id}\``), `docs/siem.md has no row for ${id}`);
  }
});

test("search rows: people only, reads collapse by the hour, the same file twice is the same rows", () => {
  const reads = ["11:02", "11:30", "11:59"].map((t) => fromAws(trail("DescribeInstances", { source: "ec2", readOnly: true, eventTime: `2026-12-22T${t}:00Z` })));
  const events = [...reads, aws("RunInstances", { source: "ec2" }), aws("PutRolePolicy", ci), aws("ConsoleLogin", { source: "signin", userIdentity: { type: "Root" } })];
  const r = rows(events, 365);
  assert.deepEqual(r.map((x) => [x.pk, x.action, x.read]), [["ana@acme.com", "ec2:DescribeInstances", true], ["ana@acme.com", "ec2:RunInstances", false], ["aws-root", "signin:ConsoleLogin", false]]);
  assert.deepEqual(rows(events, 365), r);
  assert.equal(r[1].expires, Math.floor(Date.parse(at) / 1000) + 365 * 86400);
});
