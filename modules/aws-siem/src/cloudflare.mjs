// Cloudflare: the account audit log (version 2), with a token that can read
// it and nothing else.
import { startOf, unseen } from "./window.mjs";

const OVERLAP_MS = 15 * 60 * 1000;

export async function collect({ secret, state, now, fetch }) {
  const since = new Date(startOf(state, now, OVERLAP_MS)).toISOString(), before = new Date(now).toISOString();
  const records = [];
  let cursor = "";
  for (let page = 0; page < 20; page++) {
    const q = new URLSearchParams({ since, before, direction: "asc", limit: "1000", ...(cursor ? { cursor } : {}) });
    const res = await fetch(`https://api.cloudflare.com/client/v4/accounts/${encodeURIComponent(secret.account_id)}/logs/audit?${q}`, { headers: { authorization: `Bearer ${secret.token}` } });
    if (!res.ok) throw new Error(res.status === 401 || res.status === 403 ? "Cloudflare refused the token: it needs Audit Logs Read on this account" : `Cloudflare answered ${res.status} to the audit log`);
    const body = await res.json();
    records.push(...(body.result ?? []));
    cursor = body.result_info?.cursor ?? "";
    if (!cursor || !body.result?.length) break;
  }
  const r = unseen(records, state, now, OVERLAP_MS, (x) => x.id, (x) => Date.parse(x.action?.time) || now);
  return { kind: "audit", records: r.fresh, state: r.state };
}
