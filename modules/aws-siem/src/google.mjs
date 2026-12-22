// Google: the Admin SDK's admin and login reports. No key is stored: the
// function proves its AWS role to Google (Workload Identity Federation), which
// lets it sign as one service account, which may read audit reports through
// domain-wide delegation and nothing else.
import { createHash, createHmac } from "node:crypto";
import { startOf, unseen } from "./window.mjs";

export const SCOPE = "https://www.googleapis.com/auth/admin.reports.audit.readonly";
// Google's own figure for login events is a lag of up to a few hours.
const OVERLAP_MS = 4 * 3600 * 1000;
const APPS = ["admin", "login"];

const sha = (v) => createHash("sha256").update(v).digest("hex");
const hmac = (k, v) => createHmac("sha256", k).update(v).digest();

/** AWS Signature Version 4, for a request with an empty body. */
export function sign({ method, host, path = "/", query = "", headers, region, service, creds, now }) {
  const stamp = new Date(now).toISOString().replace(/[-:]|\.\d{3}/g, ""), day = stamp.slice(0, 8);
  const all = { host, "x-amz-date": stamp, ...(creds.sessionToken ? { "x-amz-security-token": creds.sessionToken } : {}), ...headers };
  const names = Object.keys(all).map((k) => k.toLowerCase()).sort();
  const lines = names.map((n) => `${n}:${String(all[Object.keys(all).find((k) => k.toLowerCase() === n)]).trim()}\n`).join("");
  const request = [method, path, query, lines, names.join(";"), sha("")].join("\n");
  const scope = `${day}/${region}/${service}/aws4_request`;
  const key = [region, service, "aws4_request"].reduce(hmac, hmac(`AWS4${creds.secretAccessKey}`, day));
  const signature = createHmac("sha256", key).update(["AWS4-HMAC-SHA256", stamp, scope, sha(request)].join("\n")).digest("hex");
  return { ...all, Authorization: `AWS4-HMAC-SHA256 Credential=${creds.accessKeyId}/${scope}, SignedHeaders=${names.join(";")}, Signature=${signature}` };
}

/** The proof Google asks for: a signed, unsent call to AWS's GetCallerIdentity. */
export function subjectToken({ audience, region, creds, now }) {
  const host = `sts.${region}.amazonaws.com`, query = "Action=GetCallerIdentity&Version=2011-06-15";
  const headers = sign({ method: "POST", host, query, headers: { "x-goog-cloud-target-resource": audience }, region, service: "sts", creds, now });
  return encodeURIComponent(JSON.stringify({ url: `https://${host}/?${query}`, method: "POST", headers: Object.entries(headers).map(([key, value]) => ({ key, value })) }));
}

async function post(fetch, url, body, token, what) {
  const form = body instanceof URLSearchParams;
  const res = await fetch(url, { method: "POST", headers: { "content-type": form ? "application/x-www-form-urlencoded" : "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: form ? body.toString() : JSON.stringify(body) });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`Google refused ${what}: ${out.error_description ?? out.error?.message ?? res.status}`);
  return out;
}

export async function accessToken({ secret, creds, region, now, fetch }) {
  const federated = await post(fetch, "https://sts.googleapis.com/v1/token", {
    audience: secret.audience, grantType: "urn:ietf:params:oauth:grant-type:token-exchange", requestedTokenType: "urn:ietf:params:oauth:token-type:access_token",
    scope: "https://www.googleapis.com/auth/cloud-platform", subjectTokenType: "urn:ietf:params:aws:token-type:aws4_request", subjectToken: subjectToken({ audience: secret.audience, region, creds, now }),
  }, null, "the function's AWS role (check the Workload Identity provider)");
  const at = Math.floor(now / 1000);
  const claims = { iss: secret.service_account, sub: secret.admin, scope: SCOPE, aud: "https://oauth2.googleapis.com/token", iat: at, exp: at + 600 };
  const { signedJwt } = await post(fetch, `https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/${encodeURIComponent(secret.service_account)}:signJwt`, { payload: JSON.stringify(claims) }, federated.access_token, "to sign as the service account");
  const out = await post(fetch, "https://oauth2.googleapis.com/token", new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: signedJwt }), null, "domain-wide delegation (check the client ID and scope in the Admin console)");
  return out.access_token;
}

export async function collect({ secret, state, now, fetch, creds, region }) {
  const token = await accessToken({ secret, creds: await creds(), region, now, fetch });
  const records = [], next = {};
  for (const app of APPS) {
    const from = state[app] ?? {}, items = [];
    let page = "";
    for (let i = 0; i < 20; i++) {
      const q = new URLSearchParams({ startTime: new Date(startOf(from, now, OVERLAP_MS)).toISOString(), endTime: new Date(now).toISOString(), maxResults: "1000", ...(page ? { pageToken: page } : {}) });
      const res = await fetch(`https://admin.googleapis.com/admin/reports/v1/activity/users/all/applications/${app}?${q}`, { headers: { authorization: `Bearer ${token}` } });
      const body = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(`Google answered ${res.status} to the ${app} report: ${body.error?.message ?? "no reason given"}`);
      items.push(...(body.items ?? []));
      page = body.nextPageToken ?? "";
      if (!page) break;
    }
    const r = unseen(items, from, now, OVERLAP_MS, (x) => `${x.id?.time}/${x.id?.uniqueQualifier}`, (x) => Date.parse(x.id?.time) || now);
    records.push(...r.fresh);
    next[app] = r.state;
  }
  return { kind: "audit", records, state: next };
}
