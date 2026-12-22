// GitHub: the client's own read-only app. Webhooks bring most of it as it
// happens; this reads what webhooks don't say (who owns the org, which apps are
// installed) and catches anything a missed webhook left out.
import { createSign, randomUUID } from "node:crypto";

const API = "https://api.github.com";
const b64url = (v) => Buffer.from(v).toString("base64url");

/** The token GitHub Apps sign in with: RS256, 9 minutes. */
export function appJwt({ app_id, private_key }, now = Date.now()) {
  const at = Math.floor(now / 1000);
  const body = `${b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }))}.${b64url(JSON.stringify({ iat: at - 60, exp: at + 540, iss: String(app_id) }))}`;
  return `${body}.${createSign("RSA-SHA256").update(body).sign(private_key, "base64url")}`;
}

async function call(fetch, token, path, init = {}) {
  const res = await fetch(path.startsWith("https://") ? path : `${API}${path}`, {
    ...init,
    headers: { accept: "application/vnd.github+json", authorization: `Bearer ${token}`, "user-agent": "jumpstart-siem", "x-github-api-version": "2022-11-28", ...(init.body ? { "content-type": "application/json" } : {}) },
  });
  if (!res.ok) throw Object.assign(new Error(`GitHub answered ${res.status} to ${path.replace(API, "").split("?")[0]}`), { status: res.status });
  return res;
}

/** Every page of a list. */
async function list(fetch, token, path, key) {
  const out = [];
  let next = `${API}${path}${path.includes("?") ? "&" : "?"}per_page=100`;
  for (let page = 0; next && page < 50; page++) {
    const res = await call(fetch, token, next);
    const body = await res.json();
    out.push(...(key ? body[key] : body));
    const more = /<([^>]+)>;\s*rel="next"/.exec(res.headers.get("link") ?? "")?.[1];
    next = more?.startsWith(`${API}/`) ? more : null;
  }
  return out;
}

const active = (r) => r.enforcement === "active";

/** What the org looks like now. Rulesets take one call per repo, so only when asked. */
export async function snapshot(fetch, token, org, previous, withRules) {
  const [owners, collaborators, installations, repos] = await Promise.all([
    list(fetch, token, `/orgs/${org}/members?role=admin`),
    list(fetch, token, `/orgs/${org}/outside_collaborators`),
    list(fetch, token, `/orgs/${org}/installations`, "installations"),
    list(fetch, token, `/orgs/${org}/repos?type=all`),
  ]);
  let rules = previous?.rules ?? null;
  if (withRules || !rules) {
    rules = {};
    for (const r of repos.filter((x) => !x.archived)) {
      try {
        rules[r.full_name] = (await list(fetch, token, `/repos/${r.full_name}/rulesets`)).filter(active).map((x) => x.name);
      } catch (e) {
        // A private repo on GitHub Free has no rulesets: 403.
        if (e.status !== 403 && e.status !== 404) throw e;
      }
    }
  }
  return {
    owners: owners.map((u) => u.login).sort(),
    collaborators: collaborators.map((u) => u.login).sort(),
    apps: installations.map((i) => i.app_slug).sort(),
    public: repos.filter((r) => !r.private).map((r) => r.full_name).sort(),
    private: repos.filter((r) => r.private).map((r) => r.full_name).sort(),
    rules,
  };
}

const added = (from, to) => to.filter((x) => !from.includes(x));

/** Changes between two readings that a webhook may have reported already. */
function changes(from, to) {
  const now = to.rules ?? {};
  return [
    ...added(from.apps, to.apps).map((t) => ({ change: "app_added", target: t })),
    ...added(from.collaborators, to.collaborators).map((t) => ({ change: "collaborator_added", target: t })),
    ...to.public.filter((r) => from.private.includes(r)).map((r) => ({ change: "repo_public", target: r.split("/")[1], place: r })),
    ...Object.entries(from.rules ?? {}).flatMap(([repo, names]) => (now[repo] ? added(now[repo], names).map((n) => ({ change: "ruleset_weakened", target: n, place: repo })) : [])),
  ];
}
const same = (a) => (b) => a.change === b.change && a.target === b.target && a.place === b.place;

/**
 * What changed, given the last two readings. Owners count at once: GitHub has
 * no webhook for a promotion. Everything else must show in two readings in a
 * row, so the webhook, which says who did it, always gets there first.
 */
export function diff({ older, last }, current, expectedOwners) {
  const known = expectedOwners.map((o) => o.toLowerCase());
  const surprise = (list) => list.filter((o) => !known.includes(o.toLowerCase()));
  const owners = [
    ...added(last ? last.owners : [], surprise(current.owners)).map((t) => ({ change: "owner_added", target: t })),
    ...(last ? added(current.owners, surprise(last.owners)).map((t) => ({ change: "owner_removed", target: t })) : []),
  ];
  if (!older || !last) return owners;
  const still = changes(older, current);
  return [...owners, ...changes(older, last).filter((c) => still.some(same(c)))];
}

export async function collect({ secret, state, expected, now, fetch, webhookUrl }) {
  const org = expected.github.org;
  if (!org) throw new Error("github.org is not set in jumpstart.yaml");
  const jwt = appJwt(secret, now);
  let install;
  try {
    install = await (await call(fetch, jwt, `/orgs/${org}/installation`)).json();
  } catch (e) {
    if (e.status === 404) throw new Error(`The GitHub App isn't installed on ${org} yet`);
    throw e;
  }
  const { token } = await (await call(fetch, jwt, `/app/installations/${install.id}/access_tokens`, { method: "POST" })).json();
  // Once an hour: the rulesets, and that the app still sends its webhooks here.
  const hourly = !state.hourly_at || now - Date.parse(state.hourly_at) >= 3600 * 1000;
  if (hourly && webhookUrl) {
    const hook = await (await call(fetch, jwt, "/app/hook/config")).json();
    if (hook.url !== webhookUrl) await call(fetch, jwt, "/app/hook/config", { method: "PATCH", body: JSON.stringify({ url: webhookUrl, content_type: "json" }) });
  }
  const current = await snapshot(fetch, token, org, state.last, hourly);
  const at = new Date(now).toISOString();
  return {
    kind: "state",
    records: diff({ older: state.older, last: state.last }, current, expected.github.owners).map((c) => ({ id: randomUUID(), at, place: org, ...c })),
    state: { older: state.last ?? null, last: current, hourly_at: hourly ? at : state.hourly_at },
  };
}
