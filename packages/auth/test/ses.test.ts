// The real AWS client, talking to a stand-in for SES.
import assert from "node:assert/strict";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { it } from "node:test";
import { ses } from "../src/index.ts";

it("sends through SES", async () => {
  let got: Record<string, any> = {};
  const server = createServer(async (req, res) => {
    let body = "";
    for await (const c of req) body += c;
    got = { path: req.url, signed: req.headers.authorization, ...JSON.parse(body) };
    res.setHeader("content-type", "application/json").end('{"MessageId":"1"}');
  });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  Object.assign(process.env, { AWS_ENDPOINT_URL_SESV2: `http://127.0.0.1:${(server.address() as AddressInfo).port}`, AWS_ACCESS_KEY_ID: "test", AWS_SECRET_ACCESS_KEY: "test" });
  await ses("Acme <login@acme.test>", { region: "us-west-2" })({ to: "lee@acme.test", subject: "Hi", text: "Hello" });
  server.close();
  server.closeAllConnections();
  assert.equal(got.path, "/v2/email/outbound-emails");
  assert.match(got.signed, /^AWS4-HMAC-SHA256 /);
  assert.equal(got.FromEmailAddress, "Acme <login@acme.test>");
  assert.deepEqual(got.Destination, { ToAddresses: ["lee@acme.test"] });
  assert.deepEqual(got.Content.Simple, { Subject: { Data: "Hi" }, Body: { Text: { Data: "Hello" } } });
});
