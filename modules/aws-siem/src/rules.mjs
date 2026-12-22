// The rules. Each looks at one event and what jumpstart.yaml says should be
// true, and returns an alert or nothing. Terraform's own changes were reviewed
// in a pull request, so they stay quiet.
//
// An alert: { key, rule, severity, status, title, detail, next_step, link, at,
// who, system, target, place }. key names the thing, not the moment, so the
// same thing seen twice alerts once.
import { awsActor } from "./normalize.mjs";

const lower = (v) => String(v ?? "").toLowerCase();
const glob = (p) => new RegExp(`^${p.replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*")}$`);

export const RULES = {
  "aws-root-signin": { severity: "critical", next: "If this wasn't planned, sign in as root yourself, change the password and MFA, and look for what was done in CloudTrail." },
  "aws-tampering": { severity: "critical", next: "Ask the person now. If they didn't do it, end their sessions in IAM Identity Center, then run the infra-apply workflow to put the setting back." },
  "aws-iam-key": { severity: "critical", next: "People sign in through Identity Center and CI through OIDC, so nobody should need this key. Delete it unless you know why it exists." },
  "aws-org-access-role": { severity: "warning", next: "This role has full access to the account and skips Identity Center. Check that the person had a reason, and use a grant next time." },
  "github-owner": { severity: "critical", next: "Remove the owner in the organization's People page, or add them to jumpstart.yaml if they should be one." },
  "github-repo-public": { severity: "critical", next: "Make the repo private again, then treat every secret that was ever in it as leaked and replace it." },
  "github-ruleset": { severity: "critical", next: "Run the infra-apply workflow to put the rule back, and check what was merged while it was off." },
  "github-app": { severity: "warning", next: "Open the app's permissions. Uninstall it unless someone on your team chose it. Add its slug to siem.trusted_github_apps to stop hearing about its changes." },
  "github-collaborator": { severity: "warning", next: "Check that this person should have access. Outside collaborators aren't covered by offboarding." },
  "google-super-admin": { severity: "critical", next: "Remove the role in the Google Admin console unless you meant it. Super admins can change every sign-in." },
  "google-delegation": { severity: "critical", next: "Domain-wide delegation lets an app act as any user. Remove the client ID in the Google Admin console unless you just set it up." },
  "google-signin": { severity: "warning", next: "Ask the person if it was them. If not, reset their password and sign them out of every session in the Google Admin console." },
  "google-2sv-off": { severity: "warning", next: "Ask them to turn 2-Step Verification back on. Without it, a stolen password is enough." },
  "cloudflare-credential": { severity: "critical", next: "Roll or delete the token, or remove the member, unless you know who asked for it." },
  "cloudflare-setting": { severity: "warning", next: "Check the change is right, then put it in jumpstart.yaml, or the next apply undoes it." },
  "source-quiet": { severity: "warning", next: "Open the SIEM's sources in Jumpstart's app: it says what failed. Until it's back, nothing from this system is checked." },
};

const link = {
  cloudtrail: (e) => `https://${e.raw.awsRegion ?? "us-east-1"}.console.aws.amazon.com/cloudtrailv2/home?region=${e.raw.awsRegion ?? "us-east-1"}#/events/${e.id}`,
  people: (x) => `https://github.com/orgs/${x.github.org}/people?query=role%3Aowner`,
  outside: (x) => `https://github.com/orgs/${x.github.org}/outside-collaborators`,
  apps: (x) => `https://github.com/organizations/${x.github.org}/settings/installations`,
  repo: (full) => `https://github.com/${full}/settings`,
  rules: (full) => `https://github.com/${full}/settings/rules`,
  user: (email) => `https://admin.google.com/ac/search?query=${encodeURIComponent(email)}&tab=USERS`,
  roles: () => "https://admin.google.com/ac/roles",
  delegation: () => "https://admin.google.com/ac/owl/domainwidedelegation",
  cloudflare: (x) => `https://dash.cloudflare.com/${x.cloudflare.account_id ? `${x.cloudflare.account_id}/audit-log` : "?to=/:account/audit-log"}`,
};

/** A person as an alert names them: their name if we know it. */
export const personName = (who, expected) => {
  if (!who) return "";
  if (who === "aws-root") return "The root user";
  return expected.people?.[who]?.name ?? who.replace(/^(aws|github):/, "");
};

function alert(rule, e, x, { subject, title, detail, link: href, severity, status }) {
  const r = RULES[rule];
  return {
    key: `${rule}|${subject}`, rule, severity: severity ?? r.severity, status: status ?? "open",
    title, detail: detail ?? "", next_step: r.next, link: href ?? null,
    at: e.at, who: e.who ?? e.actor ?? "", system: e.system, target: e.target, place: e.place,
  };
}

// ---- AWS -----------------------------------------------------------------------------

const TAMPER = {
  cloudtrail: ["StopLogging", "DeleteTrail", "UpdateTrail", "PutEventSelectors"],
  guardduty: ["DeleteDetector", "UpdateDetector", "DisassociateFromAdministratorAccount", "DisassociateFromMasterAccount", "StopMonitoringMembers", "DeleteMembers", "DisassociateMembers", "DisableOrganizationAdminAccount"],
  organizations: ["DetachPolicy", "DeletePolicy", "UpdatePolicy", "DisablePolicyType", "LeaveOrganization"],
};
// Only on the log buckets, and only on the SIEM's own parts.
const LOG_BUCKET = /^aws-security-.*-logs-.*-s3$/;
const BUCKET_CHANGES = ["DeleteBucket", "PutBucketPolicy", "DeleteBucketPolicy", "PutBucketLifecycle", "PutBucketLifecycleConfiguration", "DeleteBucketLifecycle", "PutBucketVersioning", "PutBucketObjectLockConfiguration", "PutBucketNotification", "PutBucketNotificationConfiguration", "PutBucketEncryption", "DeleteBucketEncryption"];
const SIEM_CHANGES = /^(UpdateFunctionCode|UpdateFunctionConfiguration|DeleteFunction|RemovePermission|DisableRule|DeleteRule|RemoveTargets|DeleteTable|PutFunctionConcurrency)/;

function tampers(e) {
  const [service, name] = e.action.split(":");
  if (TAMPER[service]?.includes(name)) return true;
  const p = e.raw.requestParameters ?? {};
  if (service === "s3" && BUCKET_CHANGES.includes(name)) return LOG_BUCKET.test(p.bucketName ?? "");
  if (["lambda", "events", "dynamodb"].includes(service) && SIEM_CHANGES.test(name)) {
    return /(^|[:/])aws-security-siem/.test(String(p.functionName ?? p.name ?? p.rule ?? p.tableName ?? ""));
  }
  return service === "ssm" && ["DeleteParameter", "DeleteParameters"].includes(name) && [p.name, ...(p.names ?? [])].some((n) => String(n ?? "").startsWith("/jumpstart/siem"));
}

function aws(e, x) {
  const a = awsActor(e.raw), name = e.action.split(":")[1];
  const who = personName(e.who, x) || e.actor || "Someone";
  if (e.action === "signin:ConsoleLogin" && a.kind === "root" && e.ok) {
    return [alert("aws-root-signin", e, x, { subject: `${e.place}|${e.id}`, title: "Someone signed in to AWS as root", detail: `Account ${e.place}, from ${e.ip}${e.raw.additionalEventData?.MFAUsed === "No" ? ", without MFA" : ""}.`, link: link.cloudtrail(e) })];
  }
  if (e.action === "sts:AssumeRoot" && e.ok) {
    return [alert("aws-root-signin", e, x, { subject: `${e.place}|${e.id}`, title: `${who} took root access to an AWS account`, detail: `Account ${e.raw.requestParameters?.targetPrincipal ?? e.place}, from ${e.ip}.`, link: link.cloudtrail(e) })];
  }
  // CI, StackSets and AWS itself. SCPs keep anyone else from making a role with these names.
  const quiet = a.kind === "service" || (a.kind === "role" && (glob(x.aws.ci_roles).test(a.role) || /^stacksets-exec-/.test(a.role) || /^AWSServiceRoleFor/.test(a.role)));
  if (quiet) return [];
  if (tampers(e)) {
    return [alert("aws-tampering", e, x, {
      subject: `${e.place}|${e.action}|${e.actor}|${e.target}`, severity: e.ok ? "critical" : "warning",
      title: e.ok ? `${who} changed a security control in AWS` : `${who} tried to change a security control in AWS`,
      detail: `${e.what}${e.target ? ` on ${e.target}` : ""}, in account ${e.place}.${e.ok ? "" : " AWS refused it."}`, link: link.cloudtrail(e),
    })];
  }
  if (e.ok && ["iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile"].includes(e.action)) {
    const what = { CreateUser: "an IAM user", CreateAccessKey: "a long-lived AWS access key", CreateLoginProfile: "a password for an IAM user" }[name];
    return [alert("aws-iam-key", e, x, { subject: `${e.place}|${name}|${e.raw.requestParameters?.userName ?? e.actor}`, title: `${who} created ${what}`, detail: `${e.raw.requestParameters?.userName ? `For ${e.raw.requestParameters.userName}, in` : "In"} account ${e.place}.`, link: link.cloudtrail(e) })];
  }
  if (e.ok && e.action === "sts:AssumeRole" && /:role\/OrganizationAccountAccessRole$/.test(e.raw.requestParameters?.roleArn ?? "")) {
    const account = e.raw.requestParameters.roleArn.split(":")[4];
    return [alert("aws-org-access-role", e, x, { subject: `${account}|${e.actor}`, title: `${who} used the organization's built-in admin role`, detail: `OrganizationAccountAccessRole in account ${account}.`, link: link.cloudtrail(e) })];
  }
  return [];
}

// ---- GitHub ----------------------------------------------------------------------------

/** Terraform's app, or one the client trusts. */
const trustedBot = (login, x) => {
  const slug = lower(login).replace(/\[bot\]$/, "");
  return /\[bot\]$/.test(login) && (/-terraform$/.test(slug) || x.github.trusted_apps.includes(slug));
};

function github(e, x) {
  const p = e.raw, by = personName(e.who, x) || e.actor, repo = p.repository?.full_name ?? e.place;
  const owners = x.github.owners.map(lower);
  switch (e.action) {
    case "state.owner_added":
      return owners.includes(lower(e.target)) ? [] : [alert("github-owner", e, x, { subject: lower(e.target), title: `${e.target} is a GitHub owner, and jumpstart.yaml doesn't say so`, detail: `Owners of ${x.github.org} can read and change everything in it.`, link: link.people(x) })];
    case "state.owner_removed":
      return [alert("github-owner", e, x, { subject: lower(e.target), status: "resolved", title: `${e.target} is no longer a GitHub owner`, link: link.people(x) })];
    case "state.app_added":
      return x.github.trusted_apps.includes(lower(e.target)) ? [] : [alert("github-app", e, x, { subject: lower(e.target), title: `The GitHub App ${e.target} was installed`, detail: `It can now reach ${x.github.org}.`, link: link.apps(x) })];
    case "state.collaborator_added":
      return [alert("github-collaborator", e, x, { subject: lower(e.target), title: `${e.target} was added from outside the GitHub organization`, detail: `They're an outside collaborator on at least one repo in ${x.github.org}.`, link: link.outside(x) })];
    case "state.repo_public": case "repository.publicized":
      return [alert("github-repo-public", e, x, { subject: lower(repo), title: `The repo ${e.target} is now public`, detail: `${by ? `${by} made it public. ` : ""}Anyone can read its code and history.`, link: link.repo(repo) })];
    case "state.ruleset_weakened": case "repository_ruleset.deleted": case "branch_protection_rule.deleted":
      return [alert("github-ruleset", e, x, { subject: `${lower(repo)}|${lower(e.target)}`, title: `A branch rule was turned off in ${repo.split("/").pop()}`, detail: `${e.target}${by ? `, by ${by}` : ""}. Changes may reach that branch without review.`, link: link.rules(repo) })];
    case "repository_ruleset.edited": {
      const off = p.repository_ruleset?.enforcement !== "active";
      return [alert("github-ruleset", e, x, { subject: `${lower(repo)}|${lower(e.target)}`, severity: off ? "critical" : "warning", title: off ? `A branch rule was turned off in ${repo.split("/").pop()}` : `${by} changed a branch rule in ${repo.split("/").pop()}`, detail: `${e.target}, by ${by}, outside Terraform.`, link: link.rules(repo) })];
    }
    case "branch_protection_rule.edited":
      return [alert("github-ruleset", e, x, { subject: `${lower(repo)}|${lower(e.target)}`, severity: "warning", title: `${by} changed a branch rule in ${repo.split("/").pop()}`, detail: `${e.target}, outside Terraform.`, link: link.rules(repo) })];
    default: return [];
  }
}

// ---- Google ----------------------------------------------------------------------------

const SUSPICIOUS = {
  suspicious_login: "Google flagged a sign-in as suspicious", suspicious_login_less_secure_app: "Google flagged a sign-in as suspicious", suspicious_programmatic_login: "Google flagged a program's sign-in as suspicious",
  user_signed_out_due_to_suspicious_session_cookie: "Google ended a session it thinks was stolen", account_disabled_hijacked: "Google disabled an account it thinks was hijacked",
  account_disabled_password_leak: "Google disabled an account whose password leaked", gov_attack_warning: "Google warned of a government-backed attack",
};

function google(e, x) {
  const name = e.action.split(".")[1], p = e.raw.params ?? {};
  const by = personName(e.who, x) || e.actor;
  const target = lower(p.USER_EMAIL), targetName = personName(target, x) || target;
  const terraform = !!x.google.terraform_admin && lower(e.actor) === lower(x.google.terraform_admin);
  if (name === "GRANT_ADMIN_PRIVILEGE" || (name === "ASSIGN_ROLE" && /_SEED_ADMIN_ROLE|super admin/i.test(String(p.ROLE_NAME ?? "")))) {
    if (terraform || x.google.super_admins.includes(target)) return [];
    return [alert("google-super-admin", e, x, { subject: target, title: `${targetName} was made a Google super admin`, detail: `By ${by}, without a grant in jumpstart.yaml.`, link: link.user(target) })];
  }
  if (name === "AUTHORIZE_API_CLIENT_ACCESS") {
    return [alert("google-delegation", e, x, { subject: String(p.API_CLIENT_NAME ?? e.id), title: "An app may now act as any Google user", detail: `${by} gave domain-wide delegation to ${p.API_CLIENT_NAME ?? "a client"}, for ${[].concat(p.API_SCOPES ?? "unknown scopes").join(", ")}.`, link: link.delegation() })];
  }
  if (SUSPICIOUS[name]) {
    const who = target || lower(p.affected_email_address) || e.who || e.actor;
    return [alert("google-signin", e, x, { subject: `${who}|${name}`, severity: ["account_disabled_hijacked", "gov_attack_warning"].includes(name) ? "critical" : "warning", title: `${SUSPICIOUS[name]}: ${personName(who, x) || who}`, detail: e.ip ? `From ${e.ip}.` : "", link: link.user(who) })];
  }
  if (name === "TURN_OFF_2_STEP_VERIFICATION") return [alert("google-2sv-off", e, x, { subject: target, title: `${by} turned off 2-Step Verification for ${targetName}`, link: link.user(target) })];
  if (name === "2sv_disable") return [alert("google-2sv-off", e, x, { subject: e.who ?? e.actor, title: `${by} turned off their 2-Step Verification`, link: link.user(e.who ?? e.actor) })];
  return [];
}

// ---- Cloudflare --------------------------------------------------------------------------

const PROTECTED = /\/dns_records|\/dnssec|\/access\/|\/settings\/(ssl|min_tls_version|tls_1_3|always_use_https|security_header|automatic_https_rewrites)|\/ssl\/|\/rulesets/;

function cloudflare(e, x) {
  if (e.read || !e.ok) return [];
  const uri = String(e.raw.raw?.uri ?? "").split("?")[0], type = lower(e.raw.action?.type), kind = lower(`${e.raw.resource?.type} ${e.raw.resource?.product}`);
  const by = personName(e.who, x) || e.actor || "Someone";
  const creates = type === "create" || type === "add" || String(e.raw.raw?.method).toUpperCase() === "POST";
  if (creates && (/\/tokens$/.test(uri) || /\b(api|account|user)[ _-]?tokens?\b/.test(kind))) {
    return [alert("cloudflare-credential", e, x, { subject: `token|${e.raw.resource?.id || e.id}`, title: `${by} created a Cloudflare API token`, detail: "Anyone holding it can use it from anywhere until it's deleted.", link: link.cloudflare(x) })];
  }
  // Terraform and other programs use a token. What's left is a person in the dashboard.
  if (!e.who) return [];
  if (creates && (/\/members$/.test(uri) || /\bmembers?\b/.test(kind))) {
    return [alert("cloudflare-credential", e, x, { subject: `member|${e.raw.resource?.id || e.id}`, title: `${by} added someone to the Cloudflare account`, detail: "Outside Terraform, so jumpstart.yaml doesn't know about them.", link: link.cloudflare(x) })];
  }
  if (PROTECTED.test(uri) || /\b(dns[ _-]?records?|dnssec|access|ssl)\b/.test(kind)) {
    return [alert("cloudflare-setting", e, x, { subject: `${e.place}|${uri || e.action}`, title: `${by} changed Cloudflare by hand`, detail: `${e.what}${e.target ? `, on ${e.target}` : ""}.`, link: link.cloudflare(x) })];
  }
  return [];
}

// ---- All of them ---------------------------------------------------------------------------

const BY_SYSTEM = { aws, github, google, cloudflare };
/** Older than this, an event is history from the first connect, not news. */
export const FRESH_MS = 24 * 3600 * 1000;

/**
 * Alerts for these events, and the keys that changes by Terraform or a
 * trusted app settle, so that the collector's next reading of the same
 * change stays quiet too.
 */
export function evaluate(events, expected, now = Date.now()) {
  const alerts = [], settled = [];
  for (const e of events) {
    if (now - Date.parse(e.at) > FRESH_MS) continue;
    const found = BY_SYSTEM[e.system]?.(e, expected) ?? [];
    if (e.system === "github" && trustedBot(e.actor, expected)) settled.push(...found.map((a) => a.key));
    else alerts.push(...found);
  }
  return { alerts, settled };
}

/** The collector's own alert: a system stopped answering, or is back. */
export function quietAlert(system, { at, error, status = "open" }) {
  const NAME = { aws: "AWS", github: "GitHub", google: "Google", cloudflare: "Cloudflare" };
  return {
    key: `source-quiet|${system}`, rule: "source-quiet", severity: RULES["source-quiet"].severity, status,
    title: status === "open" ? `The SIEM stopped hearing from ${NAME[system]}` : `The SIEM hears from ${NAME[system]} again`,
    detail: error ?? "", next_step: RULES["source-quiet"].next, link: null, at, who: "", system, target: "", place: "",
  };
}
