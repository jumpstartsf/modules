// Connects app.mjs to DynamoDB, S3, Parameter Store, EventBridge and the client's GitHub
// access app, which is in the management account.
import { readFileSync } from "node:fs";
import { gunzipSync, gzipSync } from "node:zlib";
import { createHash } from "node:crypto";
import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { BatchWriteCommand, DynamoDBDocumentClient, GetCommand, QueryCommand } from "@aws-sdk/lib-dynamodb";
import { GetObjectCommand, PutObjectCommand, S3Client } from "@aws-sdk/client-s3";
import { GetParameterCommand, PutParameterCommand, SSMClient } from "@aws-sdk/client-ssm";
import { EventBridgeClient, PutEventsCommand } from "@aws-sdk/client-eventbridge";
import { AssumeRoleCommand, STSClient } from "@aws-sdk/client-sts";
import { InvokeCommand, LambdaClient } from "@aws-sdk/client-lambda";
import { access } from "./access.mjs";

const env = process.env;
const table = env.TABLE;
const db = DynamoDBDocumentClient.from(new DynamoDBClient({}), { marshallOptions: { removeUndefinedValues: true } });
const s3 = new S3Client({}), ssm = new SSMClient({}), events = new EventBridgeClient({});
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

const store = {
  async get(pk, sk) {
    return (await db.send(new GetCommand({ TableName: table, Key: { pk, sk }, ConsistentRead: true }))).Item ?? null;
  },
  async put(items) {
    for (let i = 0; i < items.length; i += 25) {
      let batch = { [table]: items.slice(i, i + 25).map((Item) => ({ PutRequest: { Item } })) };
      for (let tries = 0; Object.keys(batch).length; tries++) {
        if (tries > 7) throw new Error("DynamoDB kept refusing writes");
        if (tries) await wait(50 * 2 ** tries);
        batch = (await db.send(new BatchWriteCommand({ RequestItems: batch }))).UnprocessedItems ?? {};
      }
    }
  },
  /** Newest first. from and to are times; next is where the last page ended. */
  async query(pk, { from, to, limit = 1000, next } = {}) {
    const range = from && to;
    const r = await db.send(new QueryCommand({
      TableName: table, ScanIndexForward: false, Limit: limit,
      KeyConditionExpression: range ? "pk = :pk AND sk BETWEEN :from AND :to" : "pk = :pk",
      // "~" sorts after every time.
      ExpressionAttributeValues: { ":pk": pk, ...(range ? { ":from": from, ":to": `${to}~` } : {}) },
      ...(next ? { ExclusiveStartKey: { pk, sk: next } } : {}),
    }));
    return { items: r.Items ?? [], next: r.LastEvaluatedKey?.sk ?? null };
  },
};

const archive = {
  async read(Bucket, Key) {
    const r = await s3.send(new GetObjectCommand({ Bucket, Key }));
    return JSON.parse(gunzipSync(Buffer.from(await r.Body.transformToByteArray())).toString("utf8"));
  },
  async write(source, kind, records, now) {
    const at = new Date(now).toISOString(), body = JSON.stringify({ source, kind, written_at: at, records });
    const name = `${at.replace(/[:.]/g, "-")}-${createHash("sha256").update(body).digest("hex").slice(0, 16)}`;
    // Object Lock needs a checksum on every upload.
    await s3.send(new PutObjectCommand({ Bucket: env.BUCKET, Key: `siem/${source}/${at.slice(0, 10).replaceAll("-", "/")}/${name}.json.gz`, Body: gzipSync(body), ContentType: "application/json", ContentEncoding: "gzip", ChecksumAlgorithm: "SHA256" }));
  },
};

const kept = new Map();
const secrets = {
  async get(name) {
    const was = kept.get(name);
    if (was && Date.now() - was.at < 5 * 60_000) return was.value;
    let value = null;
    try {
      value = JSON.parse((await ssm.send(new GetParameterCommand({ Name: `${env.PARAMETERS}/${name}`, WithDecryption: true }))).Parameter.Value);
    } catch (e) {
      if (e.name !== "ParameterNotFound") throw e;
    }
    // Only what exists is kept, so a new connection works on the next run.
    if (value) kept.set(name, { at: Date.now(), value });
    return value;
  },
  async put(name, value) {
    await ssm.send(new PutParameterCommand({ Name: `${env.PARAMETERS}/${name}`, Value: JSON.stringify(value), Type: "SecureString", Overwrite: true }));
    kept.set(name, { at: Date.now(), value });
  },
};

const bus = {
  async send(detail) {
    const r = await events.send(new PutEventsCommand({ Entries: [{ Source: env.EVENT_SOURCE, DetailType: env.EVENT_TYPE, Detail: JSON.stringify(detail) }] }));
    if (r.FailedEntryCount) throw new Error(`EventBridge refused an alert: ${r.Entries?.[0]?.ErrorMessage}`);
  },
};

export const deps = {
  store, archive, secrets, bus,
  access: access(JSON.parse(env.GITHUB_ACCESS ?? "null"), {
    signIn: async (RoleArn) => {
      const { Credentials: c } = await new STSClient({}).send(new AssumeRoleCommand({ RoleArn, RoleSessionName: "siem", DurationSeconds: 900 }));
      return { accessKeyId: c.AccessKeyId, secretAccessKey: c.SecretAccessKey, sessionToken: c.SessionToken };
    },
    invoke: async (credentials, FunctionName, what) => {
      const r = await new LambdaClient({ credentials }).send(new InvokeCommand({ FunctionName, Payload: JSON.stringify(what) }));
      const body = JSON.parse(Buffer.from(r.Payload).toString("utf8"));
      if (r.FunctionError) throw new Error(body?.errorMessage ?? r.FunctionError);
      return body;
    },
  }),
  fetch: (url, init = {}) => fetch(url, { ...init, signal: AbortSignal.timeout(20_000), redirect: "error" }),
  now: () => Date.now(),
  creds: () => s3.config.credentials(),
  expected: JSON.parse(readFileSync(new URL("./expected.json", import.meta.url), "utf8")),
  account: env.ACCOUNT, region: env.AWS_REGION, webhookUrl: env.WEBHOOK_URL, collectorRole: env.COLLECTOR_ROLE, keepDays: Number(env.KEEP_DAYS ?? 365),
};
