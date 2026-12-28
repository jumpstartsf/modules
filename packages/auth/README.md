# Sign-in for Node and TypeScript apps

Sign-in for a SaaS app, inside the app and its own Postgres. People sign in with Google or
a code sent to their email. Each belongs to a company, as an admin or a member, and admins
invite and remove their own people.

There is no outside sign-in service, no container to run, and no passwords to leak.

| | |
| --- | --- |
| **Cost** | $0. Sign-in codes and invitations cost [$0.10 per 1,000 emails](https://aws.amazon.com/ses/pricing/) on Amazon SES |
| **Needs first** | A Node app (22.18 or later) and its Postgres database. For email: SES set up for your domain ([below](#email)). For Google: an OAuth client ([below](#google)) |
| **Doesn't need** | The network module, or any other Jumpstart module. It works wherever your app runs |
| **Status** | Tested on Postgres 16. It hasn't run in a real product yet, and isn't on npm yet |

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
if (!me.company) return reply.code(403).send(); // hasn't made or joined a company yet

const { rows } = await db.query("SELECT * FROM invoices WHERE company_id = $1", [me.company.id]);
```

| | |
| --- | --- |
| `me.user` | `id`, `email`, `name` |
| `me.company` | `id`, `name` and `role` (`admin` or `member`) for the company they're working in, or null |
| `me.companies` | Every company they belong to |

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
| `POST /email/verify` `{ code }` | the same browser | Signs in |
| `GET /session` | anyone | What `auth.session` returns, or `null` |
| `POST /logout` | anyone | Signs this browser out |
| `POST /logout/everywhere` | signed in | Signs the person out of every browser |
| `POST /companies` `{ name }` | signed in | Makes a company, with this person as its admin |
| `POST /company` `{ id }` | its people | Switches the company they're working in |
| `GET /people` | its people | `members`, and for admins `invites` |
| `POST /invites` `{ email, role }` | admins | Invites someone, for 7 days. They join when they sign in with that address |
| `POST /invites/cancel` `{ email }` | admins | Cancels it |
| `POST /people/role` `{ id, role }` | admins | Changes someone's role |
| `POST /people/remove` `{ id }` | admins, or yourself | Removes someone |

A company always keeps at least one admin.

**Your own sign-in page:** set `loginPage: "/login"` and call these routes from it. It gets
`?return=` and, when Google sign-in fails, `?error=` with `cancelled`, `expired`, `failed` or
`unverified`.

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

There is no Jumpstart module for these steps yet. To send another way, pass any function:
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

These are tested, along with the kinds of problems other sign-in libraries have published. It
has not had an outside security review.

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

Use `d1(env.DB)` in place of `postgres(db)`, and `auth.handler` for the routes.

## Working on it

```sh
npm ci
npm run check
npm test                                    # on SQLite, as D1 runs it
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
