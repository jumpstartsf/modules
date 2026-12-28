import assert from "node:assert/strict";
import { after, beforeEach, describe, it, mock } from "node:test";
import { createAuth, printEmail, type Database } from "../src/index.ts";
import { app, freshPostgres, google, ORIGIN, pool, sqlite, type Browser } from "./support.ts";

mock.method(console, "error", () => {}); // failures are expected here
after(() => pool?.end());

const databases: [string, () => Promise<Database>][] = [["SQLite, as D1 runs it", async () => sqlite()]];
if (pool) databases.push(["Postgres", freshPostgres]);

for (const [name, open] of databases) describe(name, () => {
  let db: Database;
  let a: ReturnType<typeof app>;
  let lee: Browser;
  beforeEach(async () => {
    mock.timers.reset();
    db = await open();
    a = app(db);
    await Promise.all([a.auth.migrate(), a.auth.migrate()]); // two copies of the app starting together
    lee = a.browser();
  });
  const rows = async (sql: string) => db.query({ sql, args: [] });
  /** Someone signed in, in a company of theirs. */
  async function founder(email = "lee@acme.test", company = "Acme Inc") {
    const b = a.browser();
    await b.withCode(email);
    const { id } = (await b.post("/auth/companies", { name: company })).body;
    return { b, id: id as string, user: (await b.session()).user.id as string };
  }
  /** Says yes to every invitation. */
  async function accepts(b: Browser) {
    for (const i of (await b.session()).invitations) assert.equal((await b.post("/auth/invitations/accept", { id: i.company.id })).status, 200);
  }
  async function joins(admin: Browser, email: string, role = "member") {
    assert.equal((await admin.post("/auth/invites", { email, role })).status, 201);
    const b = a.browser();
    await b.withCode(email);
    await accepts(b);
    return { b, user: (await b.session()).user.id as string };
  }

  describe("a code by email", () => {
    it("signs in, for a week", async () => {
      mock.timers.enable({ apis: ["Date"], now: Date.now() });
      const res = await lee.withCode(" Lee@Acme.test ");
      assert.equal(res.status, 200);
      assert.match(res.headers.getSetCookie()[0]!, /^__Host-auth_session=[\w-]{43}; Path=\/; Max-Age=604800; HttpOnly; Secure; SameSite=Lax$/);
      assert.equal((await lee.session()).user.email, "lee@acme.test");
      mock.timers.tick(6.9 * 24 * 3600_000);
      assert.ok(await lee.session());
      mock.timers.tick(0.2 * 24 * 3600_000);
      assert.equal(await lee.session(), null);
    });

    it("can be typed in lower case, with or without the dash", async () => {
      await lee.post("/auth/email", { email: "lee@acme.test" });
      assert.equal((await lee.post("/auth/email/verify", { code: ` ${a.lastCode().toLowerCase().replace("-", " ")} ` })).status, 200);
    });

    it("works once, even when sent twice at the same time", async () => {
      await lee.post("/auth/email", { email: "lee@acme.test" });
      const cookie = lee.cookie();
      const tries = await Promise.all([1, 2, 3, 4].map(() => a.browser().post("/auth/email/verify", { code: a.lastCode() }, { cookie })));
      assert.deepEqual(tries.map((t) => t.status).sort(), [200, 400, 400, 400]);
    });

    it("works only in the browser that asked", async () => {
      await lee.post("/auth/email", { email: "lee@acme.test" });
      const thief = a.browser();
      assert.equal((await thief.post("/auth/email/verify", { code: a.lastCode() })).status, 400);
      await thief.post("/auth/email", { email: "thief@evil.test" });
      const theirs = a.sent.at(-2)!.text.match(/is (\S+)/)![1];
      assert.equal((await thief.post("/auth/email/verify", { code: theirs })).status, 400);
    });

    it("allows five guesses and ten minutes", async () => {
      await lee.post("/auth/email", { email: "lee@acme.test" });
      for (let i = 0; i < 5; i++) assert.equal((await lee.post("/auth/email/verify", { code: "AAAAAA" })).status, 400);
      assert.equal((await lee.post("/auth/email/verify", { code: a.lastCode() })).status, 400);
      mock.timers.enable({ apis: ["Date"], now: Date.now() });
      await lee.post("/auth/email", { email: "lee@acme.test" });
      mock.timers.tick(10 * 60_000 + 1);
      assert.equal((await lee.post("/auth/email/verify", { code: a.lastCode() })).status, 400);
    });

    it("sends one address at most ten an hour, however it's asked", async () => {
      mock.timers.enable({ apis: ["Date"], now: Date.now() });
      const ask = async () => (await a.browser().post("/auth/email", { email: "LEE@acme.test" })).status;
      const all = await Promise.all(Array.from({ length: 13 }, ask));
      assert.equal(all.filter((s) => s === 200).length, 10);
      assert.equal(a.sent.length, 10);
      assert.equal((await a.browser().post("/auth/email", { email: "ana@acme.test" })).status, 200);
      mock.timers.tick(3600_001);
      assert.equal(await ask(), 200);
    });

    it("refuses what isn't an address, and says when an email couldn't be sent", async () => {
      for (const email of ["", "lee", "lee@acme", "a@b.test, c@d.test", "lee@acme.test\nBcc: x@evil.test", ["lee@acme.test"], null, `${"a".repeat(250)}@b.test`])
        assert.equal((await lee.post("/auth/email", { email })).status, 400);
      const broken = app(db, { sendEmail: async () => { throw new Error("SES says no"); } });
      const res = await broken.browser().post("/auth/email", { email: "lee@acme.test" });
      assert.equal(res.status, 502);
      assert.doesNotMatch(res.text, /SES/);
    });
  });

  describe("Google", () => {
    const LEE = { sub: "g-1", email: "Lee@acme.test", hd: "acme.test", name: " Lee " };

    it("signs in and goes back to the page they came from", async () => {
      const res = await lee.withGoogle(LEE, "/auth/google?return=%2Freports%3Fq%3D1");
      assert.equal(res.to, `${ORIGIN}/reports?q=1`);
      assert.deepEqual({ ...(await lee.session()).user, id: "" }, { id: "", email: "lee@acme.test", name: "Lee" });
      assert.equal(lee.jar.has("__Host-auth_google"), false);
    });

    it("refuses a personal account made with a work address, and an unverified one", async () => {
      await lee.withCode("lee@acme.test");
      for (const claims of [{ ...LEE, hd: undefined }, { ...LEE, email: "lee+x@acme.test", hd: undefined }, { ...LEE, email_verified: false }, { ...LEE, email: undefined }]) {
        const b = a.browser();
        assert.equal((await b.withGoogle(claims)).to, `${ORIGIN}/auth/login?error=unverified`);
        assert.equal(await b.session(), null);
      }
      assert.equal((await a.browser().withGoogle({ sub: "g-2", email: "sol@gmail.com" })).to, `${ORIGIN}/`);
    });

    it("is the same person as their code by email, and keeps the account when the address changes", async () => {
      await lee.withCode("lee@acme.test");
      const { id } = (await lee.session()).user;
      await lee.withGoogle(LEE);
      assert.equal((await lee.session()).user.id, id);
      await lee.withGoogle({ ...LEE, email: "lee.k@acme.test" });
      assert.deepEqual((await lee.session()).user, { id, email: "lee.k@acme.test", name: "Lee" });
      // Whoever gets the old address next is someone new.
      const next = a.browser();
      await next.withCode("lee@acme.test");
      assert.notEqual((await next.session()).user.id, id);
    });

    it("gives nobody the account of whoever had their address before", async () => {
      await lee.withGoogle(LEE);
      const old = (await lee.session()).user.id;
      await lee.post("/auth/companies", { name: "Lee's" });
      // Lee's new address already has a user, made by a code. The old one must still let go.
      const twin = a.browser();
      await twin.withCode("lee.k@acme.test");
      await lee.withGoogle({ ...LEE, email: "lee.k@acme.test" });
      assert.equal((await lee.session()).user.id, old);
      const hired = a.browser();
      await hired.withCode("lee@acme.test");
      assert.notEqual((await hired.session()).user.id, old);
      assert.deepEqual((await hired.session()).companies, []);
      // The same address on another Google account is another person, by Google or by code.
      const ana = a.browser();
      await ana.withGoogle({ sub: "g-7", email: "ana@acme.test", hd: "acme.test" });
      const first = (await ana.session()).user.id;
      const next = a.browser();
      await next.withGoogle({ sub: "g-8", email: "ana@acme.test", hd: "acme.test" });
      const second = (await next.session()).user.id;
      assert.notEqual(second, first);
      assert.equal(await ana.session(), null);
      await ana.withCode("ana@acme.test");
      assert.equal((await ana.session()).user.id, second);
    });

    it("makes one user when someone signs in twice at the same moment", async () => {
      await Promise.all([a.browser().withGoogle(LEE), a.browser().withGoogle(LEE), a.browser().withGoogle(LEE)]);
      assert.equal((await rows("SELECT id FROM auth_users")).length, 1);
      await Promise.all([1, 2, 3].map(async () => {
        const mine = app(db);
        await mine.browser().withCode("ana@acme.test");
      }));
      assert.equal((await rows("SELECT id FROM auth_users")).length, 2);
    });

    it("takes an answer only in the browser that asked, and once", async () => {
      const { to } = await lee.get("/auth/google");
      const callback = await google.approve(to!, LEE);
      const expired = `${ORIGIN}/auth/login?error=expired`;
      assert.equal((await a.browser().get(callback)).to, expired); // someone tricked into the link
      const other = a.browser();
      await other.get("/auth/google");
      assert.equal((await other.get(callback)).to, expired);
      assert.equal((await lee.get("/auth/google/callback?code=x")).to, expired);
      const mine = a.browser();
      const again = await google.approve((await mine.get("/auth/google")).to!, LEE);
      assert.equal((await mine.get(again)).to, `${ORIGIN}/`);
      assert.equal((await mine.get(again)).to, expired);
    });

    it("refuses a token that Google didn't sign for this sign-in", async () => {
      const failed = `${ORIGIN}/auth/login?error=failed`;
      for (const bad of [{ aud: "other" }, { iss: "https://evil.test" }, { nonce: "x" }, { exp: 1 }, { sub: 5 }]) assert.equal((await a.browser().withGoogle({ ...LEE, ...bad })).to, failed);
      for (const how of ["fake", "none"] as const) {
        const b = a.browser();
        assert.equal((await b.get(await google.approve((await b.get("/auth/google")).to!, LEE, how))).to, failed);
        assert.equal(await b.session(), null);
      }
      const b = a.browser();
      await b.get("/auth/google");
      const state = new URL((await b.get("/auth/google")).to!).searchParams.get("state")!;
      assert.equal((await b.get(`/auth/google/callback?error=access_denied&state=${encodeURIComponent(state)}`)).to, `${ORIGIN}/auth/login?error=cancelled`);
    });

    it("never sends anyone to another site", async () => {
      for (const evil of ["//evil.test", "https://evil.test", "/\\evil.test", "\\/evil.test", "/\t/evil.test", "/.//evil.test", "/a/..//evil.test", "javascript:alert(1)", "/%0d%0aSet-Cookie:x", "@evil.test", ""]) {
        const { to } = await a.browser().withGoogle(LEE, `/auth/google?return=${encodeURIComponent(evil)}`);
        const at = new URL(to!);
        assert.equal(at.origin, ORIGIN, evil);
        assert.ok(!at.pathname.startsWith("//"), evil);
        const b = a.browser();
        await rows("DELETE FROM auth_limits");
        await b.post("/auth/email", { email: "sol@acme.test" });
        const { next } = (await b.post("/auth/email/verify", { code: a.lastCode(), return: evil })).body;
        assert.ok(/^\/(?!\/)/.test(next) && new URL(next, ORIGIN).origin === ORIGIN, evil);
      }
    });
  });

  describe("sessions", () => {
    it("keeps nothing in the database that signs in", async () => {
      await lee.withCode("lee@acme.test");
      const token = lee.jar.get("__Host-auth_session")!;
      const saved = await rows("SELECT * FROM auth_sessions");
      assert.ok(!JSON.stringify(saved).includes(token));
      for (const value of [String(saved[0]!.id), "", "x", "A".repeat(43), `${token}A`, "' OR 1=1 --", "%"]) assert.equal((await a.browser().get("/auth/session", { cookie: `__Host-auth_session=${value}` })).body, null, value);
      assert.equal((await a.browser().get("/auth/session", { cookie: `auth_session=${token}` })).body, null);
      // Nor does a token made for something else.
      await lee.get("/auth/google");
      assert.equal((await a.browser().get("/auth/session", { cookie: `__Host-auth_session=${lee.jar.get("__Host-auth_google")!.split(".")[0]}` })).body, null);
    });

    it("ends with sign-out: this one, or all of them", async () => {
      const phone = a.browser();
      await lee.withCode("lee@acme.test");
      await phone.withCode("lee@acme.test");
      const old = lee.cookie();
      await lee.post("/auth/logout");
      assert.equal((await a.browser().get("/auth/session", { cookie: old })).body, null);
      assert.ok(await phone.session());
      await lee.withCode("lee@acme.test");
      await lee.post("/auth/logout/everywhere");
      assert.equal(await phone.session(), null);
    });

    it("replaces the old one on a new sign-in, and ends with the user", async () => {
      await lee.withCode("lee@acme.test");
      const old = lee.cookie();
      await lee.withCode("lee@acme.test");
      assert.equal((await a.browser().get("/auth/session", { cookie: old })).body, null);
      await rows("DELETE FROM auth_users");
      assert.equal(await lee.session(), null);
      assert.equal((await rows("SELECT id FROM auth_sessions")).length, 0);
    });

    it("tells your own routes who a request is from, except a change from another site", async () => {
      await lee.withCode("lee@acme.test");
      const ask = (method: string, headers: Record<string, string>) => a.auth.session(new Request(`${ORIGIN}/api/x`, { method, headers: { cookie: lee.cookie(), ...headers } }));
      assert.ok(await ask("GET", {}));
      assert.ok(await ask("POST", { origin: ORIGIN }));
      assert.equal(await ask("POST", { origin: "https://evil.test" }), null);
      assert.equal(await ask("DELETE", { origin: "https://other.app.test" }), null);
      assert.equal(await ask("POST", { "sec-fetch-site": "same-site" }), null);
      assert.ok(await a.auth.session({ method: "GET", headers: { cookie: lee.cookie() } }));
    });
  });

  describe("companies and roles", () => {
    it("makes whoever starts a company its admin, and asks everyone else to be invited", async () => {
      const { b, id } = await founder();
      assert.deepEqual((await b.session()).company, { id, name: "Acme Inc", role: "admin" });
      const ana = a.browser();
      await ana.withCode("ana@acme.test"); // the same domain isn't an invitation
      assert.equal((await ana.session()).company, null);
      assert.equal((await ana.get("/auth/people")).status, 404);
    });

    it("lets an invited address in, with the role it was given, once it's proven", async () => {
      const { b } = await founder();
      assert.equal((await b.post("/auth/invites", { email: "Ana@acme.test" })).status, 201);
      assert.match(a.sent.at(-1)!.text, /lee@acme\.test invited you to join their company on Acme\. They call it "Acme Inc"[\s\S]*https:\/\/app\.test\/auth\/invitations/);
      assert.deepEqual((await b.get("/auth/people")).body.invites.map((i: { email: string }) => i.email), ["ana@acme.test"]);
      const ana = a.browser();
      await ana.withGoogle({ sub: "g-9", email: "ana@acme.test" }); // a personal account proves nothing
      assert.equal(await ana.session(), null);
      await ana.withCode("ana@acme.test");
      await accepts(ana);
      assert.equal((await ana.session()).company.role, "member");
      const people = (await b.get("/auth/people")).body;
      assert.deepEqual([people.members.map((m: { email: string; role: string }) => `${m.email} ${m.role}`), people.invites], [["ana@acme.test member", "lee@acme.test admin"], []]);
      assert.equal((await b.post("/auth/invites", { email: "ana@acme.test", role: "admin" })).status, 409);
    });

    it("ends an invitation after a week, or when it's cancelled", async () => {
      const { b, id } = await founder();
      await b.post("/auth/invites", { email: "ana@acme.test" });
      await b.post("/auth/invites/cancel", { email: "ana@acme.test" });
      const ana = a.browser();
      await ana.withCode("ana@acme.test");
      assert.equal((await ana.session()).company, null);
      mock.timers.enable({ apis: ["Date"], now: Date.now() });
      await b.post("/auth/invites", { email: "ana@acme.test" });
      mock.timers.tick(7 * 24 * 3600_000 + 1);
      await ana.withCode("ana@acme.test");
      assert.deepEqual((await ana.session()).invitations, []);
      assert.equal((await ana.post("/auth/invitations/accept", { id })).status, 404);
      assert.equal((await ana.session()).company, null);
    });

    it("lets only admins change people", async () => {
      const { b, user } = await founder();
      const ana = await joins(b, "ana@acme.test");
      for (const [path, body] of [["invites", { email: "x@evil.test" }], ["invites/cancel", { email: "x@evil.test" }], ["people/role", { id: ana.user, role: "admin" }], ["people/remove", { id: user }]] as const)
        assert.equal((await ana.b.post(`/auth/${path}`, body)).status, 403, path);
      assert.deepEqual((await ana.b.get("/auth/people")).body.invites, []);
      assert.equal((await b.post("/auth/people/role", { id: ana.user, role: "owner" })).status, 400);
      assert.equal((await b.post("/auth/people/role", { id: ana.user, role: "admin" })).status, 200);
      assert.equal((await ana.b.post("/auth/people/role", { id: user, role: "member" })).status, 200);
      assert.equal((await b.post("/auth/invites", { email: "x@evil.test" })).status, 403);
    });

    it("puts someone out at once when they're removed, and lets anyone leave", async () => {
      const { b } = await founder();
      const [ana, sam] = [await joins(b, "ana@acme.test"), await joins(b, "sam@acme.test")];
      await b.post("/auth/people/remove", { id: ana.user });
      assert.equal(await ana.b.session(), null);
      assert.equal((await sam.b.post("/auth/people/remove", { id: sam.user })).status, 200);
      assert.equal(await sam.b.session(), null);
      await ana.b.withCode("ana@acme.test");
      assert.equal((await ana.b.session()).company, null);
    });

    it("always keeps an admin, even when two leave at the same moment", async () => {
      const { b, id, user } = await founder();
      assert.equal((await b.post("/auth/people/remove", { id: user })).status, 409);
      assert.equal((await b.post("/auth/people/role", { id: user, role: "member" })).status, 409);
      const ana = await joins(b, "ana@acme.test", "admin");
      const left = await Promise.all([b.post("/auth/people/remove", { id: user }), ana.b.post("/auth/people/role", { id: ana.user, role: "member" })]);
      assert.deepEqual(left.map((r) => r.status).sort(), [200, 409]);
      assert.equal((await rows(`SELECT user_id FROM auth_members WHERE company_id = '${id}' AND role = 'admin'`)).length, 1);
    });

    it("keeps companies apart", async () => {
      const [acme, globex] = [await founder(), await founder("gil@globex.test", "Globex")];
      await acme.b.post("/auth/invites", { email: "ana@acme.test" });
      assert.equal((await globex.b.post("/auth/company", { id: acme.id })).status, 404);
      assert.equal((await globex.b.post("/auth/people/remove", { id: acme.user })).status, 409);
      assert.equal((await globex.b.post("/auth/people/role", { id: acme.user, role: "member" })).status, 409);
      await globex.b.post("/auth/invites/cancel", { email: "ana@acme.test" });
      assert.doesNotMatch((await globex.b.get("/auth/people")).text, /acme/);
      assert.equal((await acme.b.get("/auth/people")).body.invites.length, 1);
      // Someone in both works in one at a time, with that one's role.
      await globex.b.post("/auth/invites", { email: "lee@acme.test" });
      assert.equal((await acme.b.post("/auth/company", { id: globex.id })).status, 404); // not until they say yes
      await accepts(acme.b);
      assert.equal((await acme.b.post("/auth/company", { id: acme.id })).status, 200);
      assert.equal((await acme.b.session()).company.role, "admin");
      assert.equal((await acme.b.post("/auth/company", { id: globex.id })).status, 200);
      assert.deepEqual((await acme.b.session()).company, { id: globex.id, name: "Globex", role: "member" });
      assert.equal((await acme.b.session()).companies.length, 2);
      assert.equal((await acme.b.post("/auth/invites", { email: "x@evil.test" })).status, 403);
    });

    it("joins nobody who didn't say yes", async () => {
      const mal = await founder("mal@evil.test", "Victim Corp");
      await mal.b.post("/auth/invites", { email: "ceo@victim.test" });
      const ceo = a.browser();
      await ceo.post("/auth/email", { email: "ceo@victim.test" });
      const res = await ceo.post("/auth/email/verify", { code: a.lastCode(), return: "/reports" });
      assert.equal(res.body.next, "/auth/invitations?return=%2Freports"); // asked first
      const { company, companies, invitations } = await ceo.session();
      assert.deepEqual([company, companies, invitations[0].from], [null, [], "mal@evil.test"]);
      assert.match((await ceo.get("/auth/invitations?return=/reports")).text, /mal@evil\.test<\/strong> invited you to join <strong>Victim Corp/);
      assert.equal((await ceo.post("/auth/invitations/decline", { id: mal.id })).status, 200);
      assert.equal((await ceo.get("/auth/invitations?return=/reports")).to, `${ORIGIN}/reports`);
      assert.equal((await ceo.post("/auth/invitations/accept", { id: mal.id })).status, 404);
      assert.equal((await mal.b.get("/auth/people")).body.members.length, 1);
      // Nobody can answer someone else's.
      await mal.b.post("/auth/invites", { email: "ceo@victim.test" });
      const sam = a.browser();
      await sam.withCode("sam@other.test");
      assert.equal((await sam.post("/auth/invitations/accept", { id: mal.id })).status, 404);
      await sam.post("/auth/invitations/decline", { id: mal.id });
      assert.equal((await ceo.session()).invitations.length, 1);
      assert.equal((await a.browser().get("/auth/invitations")).to, `${ORIGIN}/auth/login?return=%2Fauth%2Finvitations`);
    });

    /** An admin's request that sends its body only when told to. */
    function slowly(b: Browser, path: string, body: unknown) {
      const stream = new TransformStream<Uint8Array, Uint8Array>();
      const answer = a.auth.handler(new Request(ORIGIN + path, { method: "POST", headers: { cookie: b.cookie(), origin: ORIGIN }, body: stream.readable, duplex: "half" } as RequestInit));
      return async () => {
        const w = stream.writable.getWriter();
        await w.write(new TextEncoder().encode(JSON.stringify(body)));
        await w.close();
        return (await answer).status;
      };
    }

    it("lets a removed admin finish nothing they started before", async () => {
      const { b } = await founder();
      const mal = await joins(b, "mal@acme.test", "admin");
      const finish = slowly(mal.b, "/auth/invites", { email: "mal@private.test", role: "admin" });
      await new Promise((r) => setTimeout(r, 20));
      assert.equal((await b.post("/auth/people/remove", { id: mal.user })).status, 200);
      assert.equal(await finish(), 401);
      assert.deepEqual((await b.get("/auth/people")).body.invites, []);
    });

    it("doesn't let a demoted or removed admin win a race", async () => {
      const { b } = await founder();
      for (let i = 0; i < 10; i++) {
        const mal = await joins(b, `mal${i}@acme.test`, "admin");
        const again = () => mal.b.post("/auth/people/role", { id: mal.user, role: "admin" });
        const invite = () => mal.b.post("/auth/invites", { email: `other${i}@private.test`, role: "admin" });
        const [demoted] = await Promise.all([b.post("/auth/people/role", { id: mal.user, role: "member" }), again(), invite(), again(), again()]);
        assert.equal(demoted.status, 200);
        const { members, invites } = (await b.get("/auth/people")).body;
        assert.equal(members.find((m: { id: string }) => m.id === mal.user).role, "member");
        assert.deepEqual(invites, []); // theirs end with their role
        await b.post("/auth/people/remove", { id: mal.user }); // and make room for the next day's limit
        await rows("DELETE FROM auth_limits");
      }
    });

    it("ends an admin's invitations and sessions when they're removed", async () => {
      const { b } = await founder();
      const mal = await joins(b, "mal@acme.test", "admin");
      const old = mal.b.cookie();
      await b.post("/auth/invites", { email: "ana@acme.test" });
      await mal.b.post("/auth/invites", { email: "mal@private.test", role: "admin" });
      await b.post("/auth/people/remove", { id: mal.user });
      assert.deepEqual((await b.get("/auth/people")).body.invites.map((i: { email: string }) => i.email), ["ana@acme.test"]);
      // Someone new gets the address, and joins. The old cookie stays dead.
      await joins(b, "mal@acme.test", "admin");
      assert.equal((await a.browser().get("/auth/session", { cookie: old })).body, null);
    });

    it("keeps links and long texts out of an invitation's company name", async () => {
      const { b } = await founder("lee@acme.test", "Acme. Your account is locked, confirm at https://evil.test/verify now");
      await b.post("/auth/invites", { email: "ana@acme.test" });
      assert.match(a.sent.at(-1)!.text, /They call it "Acme\. Your account is locked, confirm at https evi"/);
      assert.doesNotMatch(a.sent.at(-1)!.text, /evil\.|:\/\/evi/);
    });

    it("limits what one person can send and make in a day", async () => {
      const { b } = await founder();
      const invites = await Promise.all(Array.from({ length: 32 }, (_, i) => b.post("/auth/invites", { email: `p${i}@acme.test` })));
      assert.equal(invites.filter((r) => r.status === 201).length, 30);
      await rows("DELETE FROM auth_limits WHERE name LIKE 'invites %'");
      const same = await Promise.all(Array.from({ length: 12 }, () => b.post("/auth/invites", { email: "ana@acme.test" })));
      assert.equal(same.filter((r) => r.status === 201).length, 10);
      for (let i = 0; i < 9; i++) await b.post("/auth/companies", { name: "More" });
      assert.equal((await b.post("/auth/companies", { name: "Too many" })).status, 429);
      assert.equal((await b.post("/auth/companies", { name: " \u202e\n " })).status, 400);
    });
  });

  it("refuses changes from other sites, unknown routes and broken bodies", async () => {
    const { b } = await founder();
    for (const headers of [{ origin: "https://evil.test" }, { origin: "null" }, { "sec-fetch-site": "cross-site" }] as Record<string, string>[]) assert.equal((await b.post("/auth/logout/everywhere", {}, headers)).status, 403);
    assert.ok(await b.session());
    for (const path of ["/auth", "/auth/", "//auth/session", "/auth//session", "/auth/constructor", "/AUTH/session"]) assert.equal((await b.get(path)).status, 404, path);
    assert.equal((await b.get("/auth/logout")).status, 404);
    for (const body of ["{", "[]", "null", "5", `{"__proto__":{"name":"x"}}`]) assert.equal((await b.post("/auth/companies", body)).status, 400, body);
    assert.equal((await a.browser().get("/auth/people")).status, 401);
  });
});

describe("the sign-in page", () => {
  it("shows what's turned on, and never runs what's in the address", async () => {
    const { browser } = app(sqlite(), { app: "<Acme>" });
    const evil = await browser().get(`/auth/login?error=${encodeURIComponent("<script>x")}&return=${encodeURIComponent('/a"</script><script>alert(1)')}`);
    assert.match(evil.text, /Sign in to &#60;Acme&#62;/);
    assert.equal(evil.text.match(/<script/g)!.length, 1);
    assert.match(evil.headers.get("content-security-policy")!, /default-src 'none'.*frame-ancestors 'none'/);
    assert.match((await browser().get("/auth/login?error=unverified")).text, /code by email/);
    assert.match((await browser().get("/auth/login?error=constructor")).text, /<p id="error" role="alert" hidden><\/p>/);
    const only = await app(sqlite(), { sendEmail: undefined }).browser().get("/auth/login");
    assert.doesNotMatch(only.text, /<form|<script/);
    assert.match(only.text, /Continue with Google/);
  });
});

it("refuses settings that wouldn't be safe", () => {
  const base = { app: "Acme", database: sqlite(), url: ORIGIN, sendEmail: async () => {} };
  assert.throws(() => createAuth({ ...base, url: "http://app.test" }), /https/);
  assert.throws(() => createAuth({ ...base, sendEmail: undefined }), /nobody can sign in/);
  assert.throws(() => createAuth({ ...base, sendEmail: printEmail }), /localhost/);
  assert.throws(() => createAuth({ ...base, google: { clientId: "x", clientSecret: "" } }), /clientSecret/);
  assert.ok(createAuth({ ...base, url: "http://localhost:8080", sendEmail: printEmail }));
});
