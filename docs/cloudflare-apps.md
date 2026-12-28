# Web apps on Cloudflare Workers

A web app with an API and a database, for $0 to $5 a month. This is where to start with a
new TypeScript app. It needs no servers and no network.

It isn't for every app. Read [the limits](#limits) before you pick it, and
[when to move up](#when-to-move-up) once it has real use.

**Not proven yet:** the module, the sample and the deploy are tested, but they haven't
run in a real Cloudflare account.

## When it fits

| Start here | Start with a [container on AWS](golden-paths.md#container-service) instead |
| --- | --- |
| A new app in TypeScript or JavaScript | An app you already have in a container, or in Python, Go, Java or Ruby |
| Pages, forms, an API, an internal tool | Video, large files in memory, machine learning, long reports |
| Data that stays well under 10 GB | A database that will pass 10 GB, or that needs Postgres |
| Work that ends when the request does | A program that always runs |
| Cloudflare may hold the data | A customer or an auditor wants it in your own AWS account |

Containers take the same few lines, and cost more:
[the environment's stack](golden-paths.md#an-environments-stack) builds a network, a load balancer and a
certificate for them.

## What you get

```yaml
# infra/jumpstart.yaml
services:
  web: { type: cloudflare, host: app.acme.com }
```

- **A copy in each environment.** Dev is at `web.dev.acme.com` and prod at
  `app.acme.com`, each with a Worker and a D1 (SQLite) database of its own.
- **The same releases as any service.** A merge to `main` goes to dev. A
  [release](releases.md) puts the exact bundle dev ran into prod. Nothing goes live
  on a merge, unlike a static site.
- **Google sign-in where you want it.** Dev is behind it by default once
  Google sign-in for Cloudflare is set up, and prod is public. `exposure: internal`
  puts prod behind it too, with `allow` and `teams` to choose who gets in.
- **Checks on every pull request.** Tests on Cloudflare's own runtime, and a scan that
  fails only on High and Critical vulnerabilities the pull request adds.
- **Undo.** A deploy that fails its health check goes back by itself.
- **Backups.** D1 can go back to any minute of the last 30 days, or 7 on the Free plan.

| Setting | Default | |
| --- | --- | --- |
| `host` | `<name>.<domain>` | Prod's address. Dev is always `<name>.dev.<domain>` |
| `database` | `true` | `false` makes no database |
| `location` | near whoever first applies it | `wnam`, `enam`, `weur`, `eeur`, `apac` or `oc`. Choose the one near your users |
| `jurisdiction` | none | `eu`, `us` or `fedramp`: a guarantee of where the data is kept |
| `exposure`, `allow`, `teams`, `session` | see above | Who gets in |
| `health_check` | `/healthz` | Must answer 200. It skips the sign-in |

**Choose `location` or `jurisdiction` before the first apply.** Changing either makes a new,
empty database.

**The app is yours.** The code, the page, the SQL and `wrangler.jsonc` live in your repo, and use
nothing from Jumpstart. The Worker and the data are in your own Cloudflare account. Only the
Terraform module and the two workflows come from Jumpstart. You can copy those into your repo too, or
do without them: a plain `npx wrangler deploy` does the job once `wrangler.jsonc` has the Worker's name,
the database's ID and each environment's settings.

## What it costs

| | Free | Workers Paid |
| --- | --- | --- |
| A month | $0 | $5 for the whole account, however many apps |
| Requests | 100,000 a day | 10 million a month, then $0.30 a million |
| CPU time | 10 ms a request | 30 million ms a month, then $0.02 a million |
| Database rows read | 5 million a day | 25 billion a month, then $0.001 a million |
| Database rows written | 100,000 a day | 50 million a month, then $1 a million |
| Database storage | 5 GB | 5 GB, then $0.75 a GB |

Static files and traffic out are free on both. An app with 30 million requests a month at
5 ms each comes to about $13.

**Get Workers Paid before real customers use the app.** Past a daily limit, the Free plan
doesn't slow down or charge you: the app or its database returns errors until midnight UTC.
The limits cover the whole account, so a busy dev app can take prod down.
[Turn it on here](https://dash.cloudflare.com/?to=/:account/workers/plans).

## Limits

| | Free | Workers Paid | Can it be raised? |
| --- | --- | --- | --- |
| Memory | 128 MB | 128 MB | No |
| CPU time per request | 10 ms | 30 seconds, up to 5 minutes with `limits.cpu_ms` | No |
| Calls to other services per request | 50 | 10,000 | Yes, with `limits.subrequests` |
| Upload size | 100 MB | 100 MB | 200 MB on a Business domain, more on Enterprise |
| **Database size** | 500 MB | **10 GB** | **No** |
| Databases | 10 | 100,000, then $0.10 a month each | No need |
| One query | 30 seconds | 30 seconds | No |
| One row | 2 MB | 2 MB | No |
| Log history | 7 days | 7 days | By sending logs elsewhere |

Waiting for a database or another service isn't CPU time. Cloudflare says the average request
uses about 2 ms. Signing someone in or building a large page takes 10 to 20 ms, which is over the
Free plan's limit.

**The database is the limit you will reach first.** Three things to know about D1:

- **It runs one query at a time.** At 1 ms a query that is about 1,000 a second. At 100 ms
  it is 10. When too many wait, they fail with an "overloaded" error. So one slow query
  without an index can stop the whole app.
- **It lives in one place.** The app's code runs near each user, but every query travels to
  the database.
- **It isn't Postgres.** It has no extensions, no stored procedures, and no transaction that
  your code can hold open. `DB.batch()` runs several statements as one.

**What this golden path doesn't include:**

- A preview address for each pull request. Try changes with `dev up`, then in dev.
- File storage, scheduled jobs and queues. The deploy passes on R2, cron triggers and Queues
  if you add them to `wrangler.jsonc`, but Jumpstart doesn't create them.
- An uptime promise. Cloudflare gives one only on an
  [Enterprise contract](https://www.cloudflare.com/workers-service-level-agreement).
- Sign-in for your customers. That is yours to choose and run: an open-source library in your app, or
  a service. Jumpstart has no package for it. The Google sign-in here is only for your own team.
- Jumpstart's monitoring, which watches AWS. Logs and errors are in the Cloudflare dashboard.

## When to move up

Look at these once a month, or when something feels slow. They are on the Worker's and the
database's Metrics tabs in the
[Cloudflare dashboard](https://dash.cloudflare.com/?to=/:account/workers-and-pages).

| What you see | Do this |
| --- | --- |
| Customers about to use it, or over 50,000 requests a day | [Workers Paid](#1-workers-paid), $5 |
| Error 1102 on Free, with `exceededCpu` in the metrics | [Workers Paid](#1-workers-paid) |
| "D1 is overloaded", or queries over 50 ms | [Fix the queries](#2-get-more-out-of-d1) first |
| **A database over 5 GB**, or that will be within six months | [Postgres](#3-postgres-behind-the-same-app). Don't wait for 10 GB: writes fail there |
| You need Postgres features, or reports that scan everything | [Postgres](#3-postgres-behind-the-same-app) |
| Error 1102 with `exceededMemory`, or work over 5 minutes | [A container](#4-containers) |
| A library that doesn't run on Workers, or a program that always runs | [A container](#4-containers) |
| A customer or an auditor asks for your own AWS account, a private network or an SLA | [AWS](#4-containers), or Cloudflare Enterprise for the SLA |
| Uploads over 100 MB | Upload straight to storage such as R2, before you pay for a Business domain |

Paying more doesn't remove the 128 MB of memory, the 10 GB a database can hold, or the
one-query-at-a-time rule. For those, change the design or the provider.

### 1. Workers Paid

$5 a month. [Turn it on](https://dash.cloudflare.com/?to=/:account/workers/plans). Nothing in the
app changes. The domain's own plan (Pro, Business) is separate, and doesn't raise these limits.

### 2. Get more out of D1

In this order:

1. Add an index for every column you filter or sort by, and a `LIMIT` to every list. Cloudflare
   counts the rows a query reads, not the ones it returns, so this also lowers the bill.
2. Delete or archive old rows, and keep files out of the database.
3. Give each customer a database of its own, if their data never mixes. Each has its own
   10 GB and its own queue. Jumpstart makes one database per app, so the rest would be yours
   to create.
4. Read replicas put copies near your users at no extra cost, and take load off the main one.
   They are in beta, and Jumpstart leaves them off.

### 3. Postgres behind the same app

Keep the Worker and move only the data. [Hyperdrive](https://developers.cloudflare.com/hyperdrive/)
connects Workers to a Postgres database anywhere, such as Neon, Supabase or Amazon RDS, and keeps
its connections open. It is included in both plans.

- The SQL differs, so every query in the app has to be checked and most change.
- `npx wrangler d1 export` writes the data as SQL. The database answers nothing else while it runs,
  so plan a pause.
- The Postgres provider bills you. The smallest one on AWS is about $15 a month, without its
  network.
- Jumpstart doesn't create the database or the Hyperdrive config. The deploy passes on the
  `hyperdrive` setting in `wrangler.jsonc`.

### 4. Containers

Move the app to the [container service](golden-paths.md#container-service) on AWS, with
[Postgres](golden-paths.md#postgres-database). One service with its database is about
$100 a month for dev and prod together, against $5 here.

- The app is written with [Hono](https://hono.dev), which also runs on Node. The routes stay. The
  database calls, the static files and the settings change.
- It needs the AWS foundation and [a network](golden-paths.md#an-environments-network) first.
- Move the data as in step 3, then point `host` at the new service.

[Cloudflare Containers](https://developers.cloudflare.com/containers/) are a middle step, with up to
4 vCPU and 12 GB in their standard sizes, on Workers Paid. They suit one heavy job beside the app.
This golden path doesn't deploy them.

## Set it up

First, [`cf-account` and `gh-org`](../modules/README.md) have to be applied, with your domain
on Cloudflare.

1. **Add the app.** `cp -R samples/cloudflare services/web`. For another name than `web`, copy
   `.github/workflows/deploy-web.yml` and replace `web` in it.
2. **Let Terraform make Workers and databases.** Add **Workers Scripts: Edit** and **D1: Edit** to the
   `CLOUDFLARE_API_TOKEN` that applies `infra/`, and **Read** of both to
   `CLOUDFLARE_API_TOKEN_READONLY`, on [your API tokens](https://dash.cloudflare.com/profile/api-tokens).
3. **Add the service** to `infra/jumpstart.yaml` as above, and merge it. An older setup also needs
   `module "apps"` from the starter's
   [cloudflare stack](../starter/infra/foundation/cloudflare/main.tf).
4. **Make a key for deploys.** [This link](https://dash.cloudflare.com/?to=/:account/api-tokens&permissionGroupKeys=%5B%7B%22key%22%3A%22workers_scripts%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22d1%22%2C%22type%22%3A%22edit%22%7D%5D&name=app%20deploys)
   opens a new token with only Workers Scripts and D1. Save it as the secret `CLOUDFLARE_API_TOKEN` in
   the repo's `dev` and `prod` environments, under Settings > Environments.
   Cloudflare can't limit a token to one app, so this one can change every Worker and database in the
   account. That is why it never goes in a repository secret, which any branch could use.
5. **Deploy.** Merge the app, or run `deploy web` by hand on `main`.
6. Require the `web ready` check, as for [any service](releases.md).

On GitHub Free, private repos have no environments. Save the key as a repository secret, and pass
`account_id` to the two deploy jobs.

## Day to day

| | |
| --- | --- |
| Run it | `dev up web`, with a database on your machine |
| Test it | `dev test web` |
| Change the database | Add the next file to `migrations/`. It runs before the new code is live, so it must work with the old code too: add first, remove in a later release |
| Add a setting | `vars` in `wrangler.jsonc`, and `env.dev` or `env.prod` where it differs |
| Add a secret | `npx wrangler secret put NAME --name cf-prod-web-worker`. On your machine, `.dev.vars`, which Git ignores |
| Read logs | [Workers & Pages](https://dash.cloudflare.com/?to=/:account/workers-and-pages), the Worker, then Logs |
| Go back a version | Run `deploy web` by hand on the earlier release tag. Its bundle is kept for 90 days |
| Go back in the database | The deploy's summary has the command. It also loses everything written since |

**Deleting an app deletes its data.** Taking the service out of `jumpstart.yaml` deletes its
databases with their backups, and nobody can bring them back. The apply stops first and asks.
Export the data before you allow it: `npx wrangler d1 export cf-prod-web-d1 --remote --output web.sql`.

## If something fails

| Message | Fix |
| --- | --- |
| "The address of cf-dev-web-worker doesn't exist" | `infra apply` hasn't finished. Wait for it, then re-run the deploy |
| "Cloudflare refused to list ..." | The key lacks a permission: step 4 above |
| The health check answers 302 or 403 | `health_check` differs between `jumpstart.yaml` and the workflow |
| "Bot protection stopped the health check" | Turn off Bot Fight Mode on the domain. The deploy went through, but nobody checked it |
| Error 1027 | The Free plan's daily requests are used up |
| "The bundle this release needs can't be read" | It is older than 90 days. Release a newer commit |

Limits and prices are Cloudflare's, checked 2026-12-28:
[Workers limits](https://developers.cloudflare.com/workers/platform/limits/),
[Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/),
[D1 limits](https://developers.cloudflare.com/d1/platform/limits/),
[D1 pricing](https://developers.cloudflare.com/d1/platform/pricing/) and
[Containers limits](https://developers.cloudflare.com/containers/platform/limits/).
