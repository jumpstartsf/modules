// A made-up client, Acme, and in-memory stand-ins for everything app.mjs
// reaches: enough to run each function whole.
import { generateKeyPairSync } from "node:crypto";

export const expected = {
  client: "Acme Corp",
  people: {
    "lee@acme.com": { name: "Lee Chen", github: "leechen", status: "active" },
    "ana@acme.com": { name: "Ana Ruiz", github: "ana-ruiz", status: "active" },
    "pat@acme.com": { name: "Pat Ward", github: null, status: "active" },
  },
  person_search: true, searchers: ["lee@acme.com"], staff_search: false,
  aws: { trail: true, ci_roles: "aws-*-terraform-*-role" },
  github: { org: "acme", owners: ["leechen"], trusted_apps: ["renovate"] },
  google: { terraform_admin: "terraform@acme.com", super_admins: [] },
  cloudflare: { account_id: "0123abcd", super_admins: ["founder@acme.com"] },
};

export const NOW = Date.parse("2026-12-22T12:00:00Z");
const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
export const key = privateKey.export({ type: "pkcs1", format: "pem" });
export { publicKey };

export function world({ secrets = {}, routes = {}, ...over } = {}) {
  const w = { t: NOW, table: new Map(), objects: new Map(), sent: [], calls: [] };
  const id = (i) => `${i.pk}\n${i.sk}`;
  w.deps = {
    expected, account: "222222222222", region: "us-west-2", keepDays: 365, webhookUrl: "https://hook.lambda-url.us-west-2.on.aws/", collectorRole: "aws-security-siem-collect-role",
    now: () => w.t,
    creds: async () => ({ accessKeyId: "AKIDEXAMPLE", secretAccessKey: "secret", sessionToken: "token" }),
    store: {
      get: async (pk, sk) => structuredClone(w.table.get(id({ pk, sk })) ?? null),
      put: async (items) => items.forEach((i) => w.table.set(id(i), structuredClone(i))),
      query: async (pk, { from, to, limit = 1000, next } = {}) => {
        const all = [...w.table.values()].filter((i) => i.pk === pk && (!from || (i.sk >= from && i.sk <= `${to}~`)) && (!next || i.sk < next)).sort((a, b) => (a.sk < b.sk ? 1 : -1));
        return { items: all.slice(0, limit), next: all.length > limit ? all[limit - 1].sk : null };
      },
    },
    archive: {
      read: async (b, k) => structuredClone(w.objects.get(k)),
      write: async (source, kind, records, at) => { w.objects.set(`siem/${source}/${at}-${w.objects.size}.json.gz`, { source, kind, records }); },
    },
    secrets: { get: async (n) => secrets[n] ?? null },
    bus: { send: async (d) => { w.sent.push(d); } },
    fetch: async (url, init = {}) => {
      const path = `${init.method ?? "GET"} ${url}`;
      w.calls.push({ path, init });
      const hit = Object.entries(routes).filter(([k]) => path.startsWith(k)).sort((a, b) => b[0].length - a[0].length)[0];
      if (!hit) return new Response("{}", { status: 404 });
      const r = typeof hit[1] === "function" ? await hit[1](url, init) : hit[1];
      return r instanceof Response ? r : Response.json(r);
    },
    ...over,
  };
  /** Runs the detector over every object not yet seen, the way S3 would. */
  w.deliver = async (detect) => {
    const keys = [...w.objects.keys()].filter((k) => !w.delivered?.has(k));
    w.delivered = new Set([...(w.delivered ?? []), ...keys]);
    await detect(w.deps, { Records: keys.map((k) => ({ s3: { bucket: { name: "b" }, object: { key: encodeURIComponent(k) } } })) });
  };
  return w;
}

/** A CloudTrail record, done by a person through Identity Center unless told otherwise. */
export function trail(eventName, over = {}) {
  const { role = "AWSReservedSSO_aws-security-admin-ps_abc", session = "ana@acme.com", source = "iam", ...rest } = over;
  return {
    eventID: `e-${eventName}-${Math.round(Math.random() * 1e9)}`, eventTime: "2026-12-22T11:58:00Z", eventName, eventSource: `${source}.amazonaws.com`, awsRegion: "us-west-2",
    sourceIPAddress: "203.0.113.7", recipientAccountId: "333333333333", readOnly: false,
    userIdentity: { type: "AssumedRole", principalId: `AROAEXAMPLE:${session}`, arn: `arn:aws:sts::333333333333:assumed-role/${role}/${session}`, accountId: "333333333333", sessionContext: { sessionIssuer: { userName: role } } },
    ...rest,
  };
}
