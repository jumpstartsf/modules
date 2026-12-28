# Sign-in for Node and TypeScript apps

Sign-in for a SaaS app, inside the app and its own database: Postgres, or D1 on
[Cloudflare Workers](#cloudflare-workers). People sign in with Google or a code sent to their
email. Each belongs to a company, as an admin or a member, and admins invite and remove their own
people.

There is no outside sign-in service, no container to run, and no passwords to leak.

| | |
| --- | --- |
| **Cost** | $0. Sign-in codes and invitations cost [$0.10 per 1,000 emails](https://aws.amazon.com/ses/pricing/) on Amazon SES. Cloudflare's own email needs its $5 a month plan, with 3,000 emails included and [$0.35 per 1,000](https://developers.cloudflare.com/email-service/platform/pricing/) after that |
| **Needs first** | A Node app (22.18 or later) and its Postgres database, or a Worker and its D1 database. For email: SES or Cloudflare set up for your domain ([below](#email)). For Google: an OAuth client ([below](#google)) |
| **Doesn't need** | The network module, or any other Jumpstart module. It works wherever your app runs |
| **Status** | Tested on Postgres, and on Cloudflare's runtime with D1. It hasn't run in a real product yet, and isn't on npm yet |

## Add it

```sh
pnpm add @jumpstartsf/auth @aws-sdk/client-sesv2
```

```ts
// src/auth.ts
import { createAuth, postgres, printEmail, ses } from "@jumpstartsf/auth";
import { db } from "./db.ts"; // your app's pg Pool

const { APP_URL = "http://localhost:8080", GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET } = process.env;

export const auth = createAuth({
  app: "Acme",
  url: APP_URL, // where people open your app
  database: postgres(db),
  google: GOOGLE_CLIENT_ID && GOOGLE_CLIENT_SECRET ? { clientId: GOOGLE_CLIENT_ID, clientSecret: GOOGLE_CLIENT_SECRET } : undefined,
  // On your machine, codes are printed in the terminal.
  sendEmail: APP_URL.startsWith("http://localhost") ? printEmail : ses("Acme <login@acme.com>"),
});
```

Run `await auth.migrate()` when the app starts, after your own migrations. It makes tables
that start with `auth_`, and is safe when several copies start together.

Then give it the `/auth` routes, before anything that reads request bodies:

```ts
// Fastify
app.addHook("onRequest", async (request, reply) => {
  if (!request.url.startsWith("/auth/")) return;
  reply.hijack();
  await auth.node(request.raw, reply.raw);
});

// Express
app.use(auth.node);

// Next.js: app/auth/[...path]/route.ts. Also Hono, or anything with web Requests
export const GET = auth.handler;
export const POST = auth.handler;
```

`/auth/login` is now a working sign-in page.

## Ask who a request is from

```ts
const me = await auth.session(request);
if (!me) return reply.code(401).send();
if (!me.company) return reply.code(403).send(); // ask them to make a company, or to pick one of me.companies

const { rows } = await db.query("SELECT * FROM invoices WHERE company_id = $1", [me.company.id]);
```

| | |
| --- | --- |
| `me.user` | `id`, `email`, `name` |
| `me.company` | `id`, `name` and `role` (`admin` or `member`) for the company they're working in, or null |
| `me.companies` | Every company they belong to. Someone in several starts in the one they joined first |

It reads the database each time, so someone who is removed or signed out is out on their
next request. It also answers null for a change (anything but GET) that another website sent.

**Keep companies apart in your own queries:** filter by `me.company.id`, never by an ID that
came from the browser.

## Routes

All under `/auth`. A POST takes JSON. An error is `{ "error": "..." }`, in words you can show.

| Route | Who | What it does |
| --- | --- | --- |
| `GET /login?return=/page` | anyone | The sign-in page |
| `GET /google?return=/page` | anyone | Goes to Google, then back to the page |
| `POST /email` `{ email }` | anyone | Sends a code |
| `POST /email/verify` `{ code, return }` | the same browser | Signs in. Answers `{ next }`, the page to go to |
| `GET /session` | anyone | What `auth.session` returns with their `invitations`, or `null` |
| `POST /logout` | anyone | Signs this browser out |
| `POST /logout/everywhere` | signed in | Signs the person out of every browser |
| `POST /companies` `{ name }` | signed in | Makes a company, with this person as its admin |
| `POST /company` `{ id }` | its people | Switches the company they're working in |
| `GET /invitations?return=/page` | signed in | A page that asks whether to join the companies that invited them |
| `POST /invitations/accept` `{ id }` | the invited address | Joins the company with this ID, and starts working in it |
| `POST /invitations/decline` `{ id }` | the invited address | Says no |
| `GET /people` | its people | `members`, and for admins `invites` |
| `POST /invites` `{ email, role }` | admins | Invites someone, for 7 days. They sign in with that address, and say yes or no |
| `POST /invites/cancel` `{ email }` | admins | Cancels it |
| `POST /people/role` `{ id, role }` | admins | Changes someone's role |
| `POST /people/remove` `{ id }` | admins, or yourself | Removes someone, and signs them out everywhere |

A company always keeps at least one admin. When an admin is removed or becomes a member, the
invitations they sent end too.

**Your own sign-in page:** set `loginPage: "/login"` and call these routes from it. It gets
`?return=` and, when Google sign-in fails, `?error=` with `cancelled`, `expired`, `failed` or
`unverified`. Pass `return` on to `/auth/google` or `/auth/email/verify`, and send people to the
`next` that comes back. Never go to `return` yourself: anyone can put another site in it.

**How long a sign-in lasts:** a week. Change it with `sessionHours`.

## Google

1. In the Google Cloud console, open
   [Clients](https://console.cloud.google.com/auth/clients) and create one of type **Web
   application**.
2. Add the redirect URI `https://<your app>/auth/google/callback`, and
   `http://localhost:8080/auth/google/callback` for your own machine.
3. Give the app the ID and secret as `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`. Keep the
   secret in Secrets Manager, not in the repo.

A personal Google account made with a work address is refused, because it keeps working after
the person leaves the company. The page tells them to use a code by email instead.

## Email

1. In the account and region your app runs in, open
   [SES identities](https://console.aws.amazon.com/ses/home#/identities), create one for your
   domain, and add the DNS records it shows.
2. [Ask AWS for production access](https://docs.aws.amazon.com/ses/latest/dg/request-production-access.html).
   Until they agree, SES only sends to addresses you've verified. AWS answers first within 96
   hours.
3. Let the app's AWS role call `ses:SendEmail` on that identity.

There is no Jumpstart module for these steps yet. On Cloudflare,
[send with its own email](#cloudflare-workers). To send another way, pass any function:
`sendEmail: async ({ to, subject, text }) => { ... }`.

**Put a rate limit in front of `POST /auth/email`**, for example in Cloudflare. The package
sends one address at most 10 codes an hour, but can't tell who is asking for many different
ones.

## What it protects against

| Attack | What stops it |
| --- | --- |
| Stealing a key and forging sign-ins | There is no key. The cookie is 32 random bytes that the database looks up |
| Reading a copy of the database | It holds hashes of cookies and codes, never the values |
| Guessing a code | A billion possible codes, 5 guesses, 10 minutes, and only in the browser that asked |
| Using a code or a Google answer twice | Each works once, also when sent twice at the same moment |
| Taking over an account by claiming its email | An address counts only once Google or a code proves it |
| Other websites sending requests as your users | `SameSite` cookies, and changes are refused when they come from another origin |
| Links that sign in and then go to another site | Only pages of your own app are allowed |
| An invitation opened by someone else | It holds no secret: only the invited address can use it |
| Pulling someone into a stranger's company | Nobody joins until they say yes, on a page that shows who invited them |
| A removed admin getting back in | Every change checks again, as it is written, that they are still an admin |
| Getting an old colleague's address, and their account with it | A new Google account on a known address is a new person |

These are tested, along with the kinds of problems other sign-in libraries have published. The
code had a separate review by an AI, and what it found is fixed. No outside company has reviewed
it.

**When you give someone's old address to a new colleague**, remove the old one from the company
first. A code by email can't tell the two apart, so the new one gets the old one's user, without
the company.

It doesn't do passwords, SAML, or sign-in with Microsoft.

## Getting updates

Your app stays on the version in its lock file until you update it. To get a pull request in
your repo for each new version, add this to `.github/dependabot.yml`, with your service's
folder:

```yaml
  - package-ecosystem: npm
    directory: /services/api
    schedule:
      interval: daily
    allow:
      - dependency-name: "@jumpstartsf/auth"
```

Your tests run on it, and your team merges it. A breaking change is a new major version.

## Cloudflare Workers

The same package, with D1 and Cloudflare's own email. It needs no compatibility flags.

```ts
import { cloudflareEmail, createAuth, d1 } from "@jumpstartsf/auth";
import { Hono } from "hono";

const auth = (env: Env) => createAuth({
  app: "Acme",
  url: env.APP_URL,
  database: d1(env.DB),
  sendEmail: cloudflareEmail(env.EMAIL, { email: "login@acme.com", name: "Acme" }),
});

const app = new Hono<{ Bindings: Env }>();
app.all("/auth/*", (c) => auth(c.env).handler(c.req.raw));
app.get("/me", async (c) => c.json(await auth(c.env).session(c.req.raw)));
export default app;
```

1. **Make the tables before the first deploy**, in place of `auth.migrate()`: copy
   `node_modules/@jumpstartsf/auth/dist/sql/auth_1.sql` into your `migrations/` folder, under your
   next number, and run `wrangler d1 migrations apply`. A version that changes the tables adds
   `auth_2.sql`, and its release notes say so.
2. **Set up email.** Add your domain to
   [Cloudflare's Email Service](https://developers.cloudflare.com/email-service/get-started/send-emails/),
   and `"send_email": [{ "name": "EMAIL" }]` to `wrangler.jsonc`. On the free plan it only sends to
   addresses you verified, so codes for customers need the $5 plan. New accounts start with a
   [low daily limit](https://developers.cloudflare.com/email-service/platform/limits/).

`wrangler dev` doesn't send emails. It prints where it saved each one.

## Working on it

```sh
npm ci
npm run check
npm test                                    # on SQLite, and on Cloudflare's runtime with D1
AUTH_TEST_DATABASE_URL=postgres://... npm test        # and on Postgres. It empties the database's public schema
```

**New versions publish themselves.** Each [release](https://github.com/jumpstartsf/modules/releases)
of this repo that changes what apps get goes to npm, with the release's version. After a
security fix, also [publish an advisory](https://github.com/jumpstartsf/modules/security/advisories/new),
so GitHub warns every repo that uses an affected version.

**The first version is published by a person**, because npm can only trust a workflow for a
package that exists. It needs the npm organization
[`jumpstartsf`](https://www.npmjs.com/org/create), and an npm account with two-factor
authentication.

1. In this folder, on an up-to-date `main`:

   ```sh
   npm login
   npm ci
   npm version 0.1.0 --no-git-tag-version
   npm publish --access public
   git restore package.json package-lock.json
   ```

2. In the [package's settings](https://www.npmjs.com/package/@jumpstartsf/auth/access), add a
   trusted publisher for GitHub Actions: organization `jumpstartsf`, repository `modules`,
   workflow `release.yml`, environment `release`, and allow `npm publish`. npm drops
   this setting unless something is published with it within 2 days. The next release of
   this repo does that.
