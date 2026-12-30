// Turns the sample events in events/ into emails, with the same language Step
// Functions runs email.jsonata in. Needs no AWS account:
//   JSONATA=<path to jsonata.js, version 2.0.6> node --test
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { createRequire } from "node:module";

const jsonata = createRequire(import.meta.url)(process.env.JSONATA ?? "jsonata");
const here = (path) => new URL(path, import.meta.url);
const code = readFileSync(here("../email.jsonata"), "utf8");
const names = { "123456789012": "acme prod" };
const sample = (name) => JSON.parse(readFileSync(here(`events/${name}.json`), "utf8"));
const write = (event, known = names) => jsonata(code).evaluate({}, { states: { input: { event, names: known } } });

test("every sample becomes an email SNS accepts", async () => {
  for (const file of readdirSync(here("events"))) {
    const { subject, message } = await write(sample(file.replace(".json", "")));
    assert.ok(subject.length > 0 && subject.length < 100, `${file}: ${subject}`);
    assert.doesNotMatch(subject, /[\x00-\x1f]/, file);
    assert.match(message, /acme prod \(123456789012\)/, file);
    assert.doesNotMatch(message, /undefined|null|\[object/, file);
    if (file !== "other.json") assert.doesNotMatch(message, /[{}]/, `${file} shows raw JSON`);
  }
});

test("a root sign-in", async () => {
  const { subject, message } = await write(sample("root-signin"));
  assert.equal(subject, "Root sign-in: acme prod");
  assert.equal(message, `Someone signed in to AWS as root.

When:      Dec 30, 2026, 10:24 UTC
Account:   acme prod (123456789012)
From:      203.0.113.10, Firefox on Windows
MFA used:  Yes

If this was you, there is nothing to do.
If not, sign in as root yourself, change the password and MFA, and check what was done:
https://us-west-2.console.aws.amazon.com/cloudtrailv2/home?region=us-west-2#/events/85df479b-0000-4000-8000-3ef00cb2afac
`);
});

test("a root sign-in without MFA says so first", async () => {
  const { message } = await write(sample("root-signin-no-mfa"));
  assert.match(message, /^Someone signed in to AWS as root, without multi-factor authentication\./);
  assert.match(message, /Edge on macOS/);
});

test("an alarm", async () => {
  const { subject, message } = await write(sample("alarm"));
  assert.equal(subject, "ALARM: aws-prod-api-5xx-alarm in acme prod");
  assert.match(message, /^api in prod returned more than 10 server errors a minute/);
  assert.match(message, /Reason: {4}1 out of the last 1 datapoints .* was greater than the threshold \(50\.0\)\n/);
  assert.match(message, /alarmsV2:alarm\/aws-prod-api-5xx-alarm\n$/);
});

test("alarms without a description, on several metrics or on other alarms", async () => {
  const math = await write(sample("alarm-metric-math"));
  assert.match(math.message, /^The alarm Total traffic\/high went off\./);
  assert.doesNotMatch(math.message, /Measures/);
  assert.match(math.message, /alarm\/Total%20traffic%2Fhigh/);
  assert.match((await write(sample("alarm-composite"))).message, /alarm:cpu transitioned to ALARM/);
});

test("security findings, AWS outages and SIEM alerts", async () => {
  assert.match((await write(sample("guardduty"))).subject, /^GuardDuty in acme prod: Credentials for the EC2 instance role .*\.\.\.$/);
  const health = await write(sample("health"));
  assert.equal(health.subject, "AWS problem: EC2 in us-west-2 (acme prod)");
  assert.match(health.message, /^We are investigating increased API error rates\.\n\nWe will post/);
  const siem = await write(sample("siem"));
  assert.equal(siem.subject, "Security: acme/app is now public");
  assert.match(siem.message, /What to do: Make the repo private again/);
});

test("a SIEM alert links only to a web page", async () => {
  const event = sample("siem");
  event.detail.link = "javascript:alert(1)";
  assert.doesNotMatch((await write(event)).message, /javascript/);
});

test("an event it doesn't know is still sent, as it came", async () => {
  const { subject, message } = await write(sample("other"));
  assert.equal(subject, "AWS alert: Backup Job State Change in acme prod");
  assert.match(message, /"state": "FAILED"/);
});

test("an account without a name goes by its ID", async () => {
  assert.equal((await write(sample("root-signin"), {})).subject, "Root sign-in: account 123456789012");
});

test("a long name or a line break in one fits the subject", async () => {
  const event = sample("alarm");
  event.detail.alarmName = `api\r\nerrors ${"x".repeat(200)}`;
  const { subject } = await write(event);
  assert.equal(subject.length, 98);
  assert.match(subject, /^ALARM: api errors x+\.\.\.$/);
});

test("an event with almost nothing in it doesn't stop the email", async () => {
  for (const name of ["alarm", "root-signin", "guardduty", "health", "siem"]) {
    const { source, account, region, detail } = sample(name);
    const least = { alarmName: detail.alarmName, userIdentity: detail.userIdentity };
    const { subject, message } = await write({ source, account, region, "detail-type": "x", detail: JSON.parse(JSON.stringify(least)) });
    assert.ok(subject && message, name);
  }
});
