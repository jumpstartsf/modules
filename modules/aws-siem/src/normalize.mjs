// Turns each system's raw audit records into one shape, which the rules and
// person search both read:
//   { id, at, system, who, actor, action, what, target, place, ip, ok, read, raw }
// who is the person's work email when the record names a person this config
// knows, "aws-root" for an AWS root user, and "<system>:<name>" otherwise.
// null who: a machine, which the rules still see but person search leaves out.

const str = (v) => (v === undefined || v === null ? "" : String(v));
const lower = (v) => str(v).trim().toLowerCase();
const isEmail = (v) => /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(str(v));
const iso = (v) => new Date(v).toISOString();
/** "PutBucketPolicy" -> "put bucket policy"; "TURN_OFF_2SV" -> "turn off 2sv". */
export const words = (v) => str(v).replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[_.]+/g, " ").trim().toLowerCase();
const sentence = (v) => v.charAt(0).toUpperCase() + v.slice(1);

// ---- AWS (CloudTrail) ----------------------------------------------------------

/** The role a session came from, and the session's name. */
export function awsActor(rec) {
  const u = rec.userIdentity ?? {};
  const session = str(u.principalId).split(":").slice(1).join(":") || str(u.arn).split("/").pop();
  const role = str(u.sessionContext?.sessionIssuer?.userName);
  if (u.type === "Root") return { kind: "root", role: "", session: "" };
  if (u.type === "IAMUser") return { kind: "user", role: "", session: str(u.userName) };
  if (u.type === "AWSService" || (u.invokedBy && !role)) return { kind: "service", role: "", session: str(u.invokedBy) };
  if (role) return { kind: "role", role, session };
  return { kind: "other", role: "", session: str(u.userName || u.type) };
}

function awsWho(rec) {
  const a = awsActor(rec);
  if (a.kind === "root") return "aws-root";
  if (a.kind === "user") return `aws:${lower(a.session)}`;
  // Identity Center names each session after the person's sign-in, their work email.
  if (a.kind === "role" && a.role.startsWith("AWSReservedSSO_") && a.session) return lower(a.session);
  return null;
}

const TARGET_KEYS = [
  "bucketName", "roleName", "userName", "functionName", "groupName", "policyArn", "policyId", "secretId", "keyId", "tableName", "trailName",
  "dBInstanceIdentifier", "dBClusterIdentifier", "cluster", "service", "instanceId", "groupId", "stackName", "logGroupName", "topicArn", "queueUrl", "roleArn", "name",
];
function awsTarget(rec) {
  const p = rec.requestParameters ?? {};
  for (const k of TARGET_KEYS) if (typeof p[k] === "string" && p[k]) return p[k];
  const item = p.instancesSet?.items?.[0]?.instanceId;
  return str(item || rec.resources?.[0]?.ARN);
}

const READ = /^(Get|List|Describe|Head|BatchGet|Lookup|Search|Select|Query|Scan|View|Preview|Test|Validate|Simulate|Check|Estimate)/;

export function fromAws(rec) {
  const service = str(rec.eventSource).replace(/\.amazonaws\.com$/, "");
  const ok = !rec.errorCode && !(rec.eventName === "ConsoleLogin" && rec.responseElements?.ConsoleLogin === "Failure");
  const read = rec.eventName !== "ConsoleLogin" && (rec.readOnly === true || rec.readOnly === "true" || READ.test(str(rec.eventName)));
  const a = awsActor(rec);
  return {
    id: str(rec.eventID),
    at: iso(rec.eventTime),
    system: "aws",
    who: awsWho(rec),
    actor: a.kind === "role" ? `${a.role}/${a.session}` : a.kind === "root" ? "root" : a.session,
    action: `${service}:${rec.eventName}`,
    what: rec.eventName === "ConsoleLogin" ? "Signed in to the AWS console" : `${service}: ${words(rec.eventName)}`,
    target: awsTarget(rec),
    place: str(rec.recipientAccountId || rec.userIdentity?.accountId),
    ip: str(rec.sourceIPAddress),
    ok,
    read,
    raw: rec,
  };
}

// ---- GitHub (webhooks, and changes the collector saw) --------------------------

/** GitHub login -> work email, from people in jumpstart.yaml. */
export function loginMap(expected) {
  return Object.fromEntries(Object.entries(expected.people ?? {}).filter(([, p]) => p.github).map(([email, p]) => [lower(p.github), email]));
}
const githubWho = (login, expected) => {
  if (!login || /\[bot\]$/.test(login)) return null;
  return loginMap(expected)[lower(login)] ?? `github:${lower(login)}`;
};

/** What a webhook is about, for "target". */
function githubTarget(event, p) {
  switch (event) {
    case "member": case "membership": case "organization": return str(p.member?.login ?? p.membership?.user?.login ?? p.invitation?.login);
    case "repository_ruleset": return str(p.repository_ruleset?.name);
    case "branch_protection_rule": return str(p.rule?.name);
    case "team": case "team_add": return str(p.team?.slug);
    case "deploy_key": return str(p.key?.title);
    default: return str(p.repository?.name);
  }
}

export function fromGithubWebhook(rec, expected) {
  const p = rec.payload ?? {};
  const login = str(p.sender?.login);
  return {
    id: str(rec.delivery),
    at: iso(rec.received_at),
    system: "github",
    who: githubWho(login, expected),
    actor: login,
    action: `${rec.event}.${str(p.action)}`,
    what: sentence(`${words(rec.event)} ${words(p.action)}`.trim()),
    target: githubTarget(rec.event, p),
    place: str(p.repository?.full_name ?? p.organization?.login),
    ip: "",
    ok: true,
    read: false,
    raw: { event: rec.event, ...p },
  };
}

/** A change the collector found by comparing two readings: GitHub doesn't say who made it. */
export function fromGithubState(rec) {
  return {
    id: str(rec.id), at: iso(rec.at), system: "github", who: null, actor: "", action: `state.${rec.change}`, what: sentence(words(rec.change)),
    target: str(rec.target), place: str(rec.place), ip: "", ok: true, read: false, raw: rec,
  };
}

// ---- Google (Admin SDK reports) -------------------------------------------------

const GOOGLE_WHAT = {
  login_success: "Signed in to Google", login_failure: "Failed to sign in to Google", logout: "Signed out of Google", login_challenge: "Was asked to prove who they are",
  login_verification: "Passed 2-Step Verification", "2sv_disable": "Turned off their own 2-Step Verification", "2sv_enroll": "Turned on 2-Step Verification",
  password_edit: "Changed their password", suspicious_login: "Google flagged a sign-in as suspicious",
};
export const googleParams = (ev) => Object.fromEntries((ev?.parameters ?? []).map((p) => [p.name, p.value ?? p.multiValue ?? p.intValue ?? p.boolValue]));

/** One activity can hold several events; each becomes its own. */
export function fromGoogle(item) {
  const email = lower(item.actor?.email);
  return (item.events ?? []).map((ev, i) => {
    const p = googleParams(ev);
    return {
      id: `${str(item.id?.uniqueQualifier)}-${i}`,
      at: iso(item.id?.time),
      system: "google",
      who: isEmail(email) ? email : null,
      actor: email || str(item.actor?.key),
      action: `${str(item.id?.applicationName)}.${str(ev.name)}`,
      what: GOOGLE_WHAT[ev.name] ?? sentence(words(ev.name)),
      target: str(p.USER_EMAIL ?? p.GROUP_EMAIL ?? p.API_CLIENT_NAME ?? p.APPLICATION_NAME ?? p.SETTING_NAME),
      place: "",
      ip: str(item.ipAddress),
      ok: ev.name !== "login_failure",
      read: false,
      raw: { ...ev, params: p },
    };
  });
}

// ---- Cloudflare (audit logs, version 2) -------------------------------------------

export function fromCloudflare(rec) {
  const email = lower(rec.actor?.email);
  // Through an API token it is a program, Terraform most of the time, even
  // though Cloudflare still names the person who owns the token.
  const person = ["dash", "oauth"].includes(rec.actor?.context) && isEmail(email);
  return {
    id: str(rec.id),
    at: iso(rec.action?.time),
    system: "cloudflare",
    who: person ? email : null,
    actor: person ? email : str(rec.actor?.token_name || email || rec.actor?.type),
    action: `${str(rec.resource?.product || rec.resource?.type)}.${str(rec.action?.type)}`,
    what: rec.action?.description ? str(rec.action.description) : sentence(`${words(rec.action?.type)} ${words(rec.resource?.type || rec.resource?.product)}`.trim()),
    target: str(rec.zone?.name || rec.resource?.id),
    place: str(rec.zone?.name),
    ip: str(rec.actor?.ip_address),
    ok: !["failure", "failed", "error"].includes(lower(rec.action?.result)) && !(Number(rec.raw?.status_code) >= 400),
    read: str(rec.raw?.method).toUpperCase() === "GET" || lower(rec.action?.type) === "view",
    raw: rec,
  };
}

// ---- Any archived object -----------------------------------------------------------

/** Every event in one archived object: a CloudTrail file, or one of the SIEM's own. */
export function normalize(body, expected) {
  if (Array.isArray(body?.Records)) return body.Records.map(fromAws);
  const list = body?.records ?? [];
  switch (`${body?.source}/${body?.kind}`) {
    case "github/webhook": return list.map((r) => fromGithubWebhook(r, expected));
    case "github/state": return list.map(fromGithubState);
    case "google/audit": return list.flatMap(fromGoogle);
    case "cloudflare/audit": return list.map(fromCloudflare);
    default: return [];
  }
}

// ---- Person search rows -------------------------------------------------------------

const cut = (v, n = 300) => (v.length > n ? `${v.slice(0, n - 1)}…` : v);
const DAY = 86400;

/**
 * The rows person search keeps. Writing the same file twice gives the same
 * rows, so a repeated S3 event changes nothing. Reads collapse to one row per
 * hour, service and action: opening one console page makes dozens.
 */
export function rows(events, keepDays) {
  const out = new Map();
  for (const e of events) {
    if (!e.who) continue;
    const at = e.read ? `${e.at.slice(0, 13)}:00:00.000Z` : e.at;
    const sk = e.read ? `${at}#read#${e.system}#${e.place}#${e.action}` : `${at}#${e.system}#${e.id}`;
    out.set(`${e.who}|${sk}`, {
      pk: e.who, sk, at, system: e.system, action: e.action, what: cut(e.what), target: cut(e.read ? "" : e.target), place: e.place,
      ip: e.ip, ok: e.ok, read: e.read, actor: cut(e.actor),
      expires: Math.floor(Date.parse(e.at) / 1000) + keepDays * DAY,
    });
  }
  return [...out.values()];
}
