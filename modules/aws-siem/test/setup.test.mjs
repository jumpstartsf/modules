// The setup scripts, run whole with stand-ins for aws, curl and gcloud on the
// PATH that write down how they were called.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

const setup = new URL("../setup/", import.meta.url).pathname;
const LOG = "333333333333";
// Made up, and must never show in the output.
const PEM = "made-up key\n", HOOK = "made-up hook value";

function run(script, args, stubs, input = "") {
  const dir = mkdtempSync(join(tmpdir(), "siem-setup-"));
  for (const [name, body] of Object.entries(stubs)) {
    writeFileSync(join(dir, name), `#!/usr/bin/env bash\nprintf '%s\\n' "${name} $*" >> "$OUT/calls"\n${body}\n`);
    chmodSync(join(dir, name), 0o755);
  }
  const r = spawnSync("bash", [join(setup, script), ...args], { input, encoding: "utf8", env: { ...process.env, GOOGLE_CLOUD_PROJECT: "", OUT: dir, PATH: `${dir}:${process.env.PATH}` } });
  const read = (f) => (existsSync(join(dir, f)) ? readFileSync(join(dir, f), "utf8") : "");
  // What each put-parameter call would have stored.
  const stored = Object.fromEntries(read("puts").split("\n").filter(Boolean).map((l) => JSON.parse(l)).map((p) => [p.Name, { ...p, Value: JSON.parse(p.Value) }]));
  return { status: r.status, out: r.stdout + r.stderr, calls: read("calls"), stored };
}
const aws = `case "$1" in sts) echo ${LOG};; ssm) f="\${*: -1}"; jq -c . "\${f#file://}" >> "$OUT/puts";; esac`;
/** Answers with this body, into -o when it's given. */
const curl = (body) => `o=/dev/stdout; for a in "$@"; do [ "$p" = -o ] && o="$a"; p="$a"; done; cat > "$o" <<'JSON'\n${body}\nJSON`;
const app = (login) => curl(JSON.stringify({ id: 42, slug: "acme-siem", pem: PEM, webhook_secret: HOOK, owner: { login } }));
const base = ["--account", LOG, "--region", "us-west-2"];

test("github: trades the code for the key, stores both parameters and links to the install page", () => {
  const r = run("connect.sh", ["github", ...base, "--org", "acme", "--code", "abc123"], { aws, curl: app("Acme") });
  assert.equal(r.status, 0, r.out);
  assert.match(r.calls, /app-manifests\/abc123\/conversions/);
  assert.deepEqual(r.stored["/jumpstart/siem/github"], { Name: "/jumpstart/siem/github", Value: { app_id: 42, private_key: PEM }, Type: "SecureString", Overwrite: true });
  assert.deepEqual(r.stored["/jumpstart/siem/github-webhook"].Value, { secret: HOOK });
  assert.match(r.out, /https:\/\/github\.com\/apps\/acme-siem\/installations\/new/);
  assert.doesNotMatch(r.out + r.calls, /made-up/);
});

test("github: refuses another org's app, and a code GitHub doesn't take", () => {
  const other = run("connect.sh", ["github", ...base, "--org", "acme", "--code", "abc123"], { aws, curl: app("evil") });
  assert.notEqual(other.status, 0);
  assert.deepEqual(other.stored, {});
  const old = run("connect.sh", ["github", ...base, "--org", "acme", "--code", "abc123"], { aws, curl: "exit 22" });
  assert.match(old.out, /works once, for an hour/);
});

test("github: a new key leaves the webhook's secret alone", () => {
  const key = join(mkdtempSync(join(tmpdir(), "siem-key-")), "new.pem");
  writeFileSync(key, "NEWKEY\n");
  const r = run("connect.sh", ["github", ...base, "--org", "acme", "--app-id", "42", "--key-file", key], { aws, curl: "exit 1" });
  assert.equal(r.status, 0, r.out);
  assert.deepEqual(Object.keys(r.stored), ["/jumpstart/siem/github"]);
  assert.deepEqual(r.stored["/jumpstart/siem/github"].Value, { app_id: 42, private_key: "NEWKEY\n" });
});

test("cloudflare: checks the token before storing it, and never shows it", () => {
  const args = ["cloudflare", ...base, "--cloudflare-account", "cf1"];
  const r = run("connect.sh", args, { aws, curl: curl("{}") }, " TOKEN1 \n");
  assert.equal(r.status, 0, r.out);
  assert.match(r.calls, /accounts\/cf1\/logs\/audit\?since=.*&before=.*&limit=1/);
  assert.deepEqual(r.stored["/jumpstart/siem/cloudflare"].Value, { token: "TOKEN1", account_id: "cf1" });
  assert.doesNotMatch(r.out + r.calls, /TOKEN1/);
  const bad = run("connect.sh", args, { aws, curl: "exit 22" }, "TOKEN1\n");
  assert.match(bad.out, /Account Settings, Read/);
  assert.deepEqual(bad.stored, {});
});

test("stops in the wrong AWS account", () => {
  const r = run("connect.sh", ["cloudflare", ...base, "--cloudflare-account", "cf1"], { aws: "echo 999999999999", curl: "exit 1" }, "TOKEN1\n");
  assert.notEqual(r.status, 0);
  assert.match(r.out, /account 999999999999, but the SIEM runs in 333333333333/);
});

test("google: trusts only the collector's role, and the command it prints works", () => {
  // Nothing exists yet, except what was just created.
  const gcloud = `case "$*" in
    *"--format=value(projectNumber)"*) echo 777;;
    *"--format=value(oauth2ClientId)"*) echo 1234567890;;
    *"service-accounts describe"*) grep -q "service-accounts create" "$OUT/calls";;
    *describe*) exit 1;;
  esac`;
  const r = run("google-cloud.sh", [...base, "--admin", "terraform@acme.com", "--project", "acme-tf"], { gcloud });
  assert.equal(r.status, 0, r.out);
  assert.match(r.calls, /create-aws aws-log-account .*--account-id=333333333333/);
  assert.match(r.calls, /startsWith\('arn:aws:sts::333333333333:assumed-role\/aws-security-siem-collect-role\/'\)/);
  assert.match(r.calls, /attribute\.aws_role\/aws-security-siem-collect-role --role=roles\/iam\.serviceAccountTokenCreator/);
  assert.match(r.out, /Client ID: +1234567890/);
  // The printed command's arguments, given to the script it names.
  assert.match(r.out, /^curl -fsSLo connect\.sh https:\/\/raw\.githubusercontent\.com\/jumpstartsf\/modules\/v1\/modules\/aws-siem\/setup\/connect\.sh$/m);
  const args = /^bash connect\.sh (.+)$/m.exec(r.out)[1].split(" ");
  const next = run("connect.sh", args, { aws });
  assert.equal(next.status, 0, next.out);
  assert.deepEqual(next.stored["/jumpstart/siem/google"].Value, {
    audience: "//iam.googleapis.com/projects/777/locations/global/workloadIdentityPools/jumpstart-siem/providers/aws-log-account",
    service_account: "jumpstart-siem@acme-tf.iam.gserviceaccount.com", admin: "terraform@acme.com",
  });
});

test("google: the last step downloads the exact connect.sh the app named, and drops any other", () => {
  const ref = "a".repeat(40);
  const gcloud = `case "$*" in *projectNumber*) echo 777;; *oauth2ClientId*) echo 1;; esac`;
  const google = (...extra) => run("google-cloud.sh", [...base, "--admin", "a@acme.com", "--project", "acme-tf", ...extra], { gcloud });
  const file = readFileSync(join(setup, "connect.sh"));
  const sha = createHash("sha256").update(file).digest("hex");
  const line = /^curl .+$/m.exec(google("--ref", ref, "--sha256", sha).out)[0];
  assert.ok(line.includes(`/modules/${ref}/modules/aws-siem/setup/connect.sh`));
  // The printed line, run where curl brings the right file, then another one.
  for (const [from, kept] of [[join(setup, "connect.sh"), true], [join(setup, "google-cloud.sh"), false]]) {
    const dir = mkdtempSync(join(tmpdir(), "siem-download-"));
    writeFileSync(join(dir, "curl"), `#!/usr/bin/env bash\ncp "${from}" connect.sh\n`);
    chmodSync(join(dir, "curl"), 0o755);
    spawnSync("bash", ["-c", line], { cwd: dir, env: { ...process.env, PATH: `${dir}:${process.env.PATH}` } });
    assert.equal(existsSync(join(dir, "connect.sh")), kept);
  }
  for (const bad of [["--ref", ref], ["--sha256", sha], ["--ref", "v1", "--sha256", sha], ["--ref", ref, "--sha256", "x; rm"]]) assert.notEqual(google(...bad).status, 0);
});

test("google: without a project, lists them and stops", () => {
  const r = run("google-cloud.sh", [...base, "--admin", "a@acme.com"], { gcloud: "echo acme-tf" });
  assert.notEqual(r.status, 0);
  assert.match(r.out, /acme-tf/);
});
