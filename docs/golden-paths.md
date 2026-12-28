# Golden paths

A golden path is a common need, such as a service with a database, that is ready to turn on with a
few lines of `infra/jumpstart.yaml`. This page says what each one costs a month and what has to exist
first.

Costs are what you pay AWS and Cloudflare, with the default settings and little traffic. Dev runs
containers on cheaper machines that AWS can interrupt. Prod gets standby databases and more copies
from the growth scale up, which costs more. Each module's page has the whole sum and what raises it.

**For a new web app, start with [Cloudflare](#web-app-on-cloudflare).** It costs $5 a month in place of
$98 for a container with Postgres. It has firm limits, so
[check that your app fits](cloudflare-apps.md#when-it-fits), and know
[when to move up](cloudflare-apps.md#when-to-move-up).

**Containers, databases and Redis can't run on Jumpstart's own setup yet.** They need `env-vpc`, the
network module, which isn't built. Until it is, use them with a network of your own.

<!-- catalog:start -->
<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

| Golden path | Dev, a month | Prod, a month | Needs first |
| --- | --- | --- | --- |
| [Dev container](#dev-container) | $0 | $0 | Docker, which is free for companies under 250 people and $10 million in revenue |
| [Web app on Cloudflare](#web-app-on-cloudflare) | $0 | $5 | `cf-account`, `gh-org` |
| [Container service](#container-service), the first in an environment | $30 | $39 | `env-vpc` (not built yet), `aws-organization`, `cf-account`, `gh-org` |
| Container service, each one after that | $6 | $11 | The first one |
| [Postgres database](#postgres-database) | $14 | $15 | `env-vpc` (not built yet), `aws-organization` |
| [Redis cache or job queue](#redis-cache-or-job-queue) | $10 | $20 | `env-vpc` (not built yet), `aws-ecs-platform` |
| [Static site](#static-site) | $0 | $0 | `cf-account`, `gh-org` |
| [App on your own machine](#app-on-your-own-machine) | $0 | $0 | `cf-account` |

## Common setups

Dev and prod together. The foundation is your accounts, audit logs and GuardDuty at the startup scale, $3 to $13 a month whatever you run. On the free scale it is under $1.

| What you run | The app | With the foundation |
| --- | --- | --- |
| A static site | $0 | $3 to $13 |
| A web app with an API and a database on Cloudflare | $5 | $8 to $18 |
| One container service | $69 | $72 to $82 |
| One container service with Postgres | $98 | $101 to $111 |
| One container service with Postgres and Redis | $128 | $131 to $141 |

GitHub Team ($4 a person) and Google Workspace ($7 a person) come on top, unless you use their free plans. So do [CI minutes](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/costs.md) past what your GitHub plan includes.

## Dev container

A new engineer runs the app, its database and its tests on day one, on their own machine.

**Cost a month:** $0

**Needs first:**

- Docker, which is free for companies under 250 people and $10 million in revenue

[How to set it up](dev-setup.md)

## Web app on Cloudflare

A web app with an API and a database, without servers or a network. The one to start with for a new TypeScript app. A database holds 10 GB at most, and an app 128 MB of memory: [when to move up](../docs/cloudflare-apps.md#when-to-move-up).

```yaml
services:
  web: { type: cloudflare, host: app.acme.com }
```

**Cost a month:**

- [`cf-app`](../modules/cf-app/README.md), each: $0 in dev, $5 in prod

**Needs first:**

- [`cf-account`](../modules/cf-account/README.md): your domain, and Google sign-in for dev and internal apps
- [`gh-org`](../modules/gh-org/README.md): the environments each app deploys from
- [A Cloudflare key for deploys](../docs/cloudflare-apps.md#set-it-up), in the repo's `dev` and `prod` environments
- Workers Scripts and D1 on the Cloudflare key that applies `infra/`

[How to set it up](cloudflare-apps.md)

## Container service

An API or web app on ECS, with HTTPS, autoscaling, alarms and safe deploys.

```yaml
services:
  api: { port: 8080 }
```

**Cost a month:**

- [`aws-ecs-platform`](../modules/aws-ecs-platform/README.md), shared by the environment: $24 in dev, $27 in prod, plus use
- [`aws-ecs-service`](../modules/aws-ecs-service/README.md), each: $6 in dev, $11 in prod, plus use

**Needs first:**

- `env-vpc` (not built yet): public subnets for the load balancer
- [`aws-organization`](../modules/aws-organization/README.md): the environment's account
- [`cf-account`](../modules/cf-account/README.md): your domain, for the certificate and each service's address
- [`gh-org`](../modules/gh-org/README.md): the GitHub environment it deploys from
- A free ACM certificate for `*.<your domain>`
- A Dockerfile whose app answers `/healthz`. The [samples](../starter/samples) have one

## Postgres database

A private database, with backups and a password nobody handles.

```yaml
databases:
  main: { mode: rds }
services:
  api: { port: 8080, database: main }
```

**Cost a month:**

- [`aws-postgres`](../modules/aws-postgres/README.md), each: $14 in dev, $15 in prod, plus use

**Needs first:**

- `env-vpc` (not built yet): private subnets in two availability zones
- [`aws-organization`](../modules/aws-organization/README.md): the environment's account

## Redis cache or job queue

A private cache for a container service, which reads it from `REDIS_URL`.

```yaml
caches:
  main: {}
services:
  api: { port: 8080, cache: main }
```

**Cost a month:**

- [`aws-redis`](../modules/aws-redis/README.md), each: $10 in dev, $20 in prod

**Needs first:**

- `env-vpc` (not built yet): private subnets in two availability zones
- [`aws-ecs-platform`](../modules/aws-ecs-platform/README.md): where its memory alarm goes

## Static site

A website on Cloudflare Pages, with a preview for each pull request.

```yaml
sites:
  web: { repo: web, host: www.acme.com }
```

**Cost a month:**

- [`cf-pages`](../modules/cf-pages/README.md), each: $0

**Needs first:**

- [`cf-account`](../modules/cf-account/README.md): your domain, and Google sign-in for previews
- [`gh-org`](../modules/gh-org/README.md): the repo each site is built from
- [Cloudflare's GitHub app](../starter/infra/CLOUDFLARE.md) installed on your organization, with the site's repo

[How to set it up](../starter/infra/CLOUDFLARE.md)

## App on your own machine

Something you run in the office, at an address of yours, behind Google sign-in or public.

```yaml
tunnels:
  office: { replicas: 2, connected: false }
services:
  grafana: { type: tunnel, tunnel: office, origin: "http://10.0.0.20:3000" }
```

**Cost a month:**

- [`cf-tunnel`](../modules/cf-tunnel/README.md), each: $0

**Needs first:**

- [`cf-account`](../modules/cf-account/README.md): your domain, and Google sign-in for internal apps
- A machine of your own that is always on, or two so that one can restart

[How to set it up](tunnels.md)

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon). Sources: [AWS](https://aws.amazon.com/pricing/), [GitHub](https://docs.github.com/en/billing/reference/actions-runner-pricing), [Google Workspace](https://workspace.google.com/pricing), [Cloudflare](https://www.cloudflare.com/plans/).

<!-- catalog:end -->
