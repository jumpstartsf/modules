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

**Containers, databases and Redis need only those lines.** [The environment's
stack](#an-environments-stack), `infra/envs/<env>`, builds what you list and joins it together:
network, load balancer, certificate and addresses too. All of it is tested with a simulated cloud, and
hasn't run in a real account yet.

<!-- catalog:start -->
<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

| Golden path | Dev, a month | Prod, a month | Needs first |
| --- | --- | --- | --- |
| [Dev container](#dev-container) | $0 | $0 | Docker, which is free for companies under 250 people and $10 million in revenue |
| [Web app on Cloudflare](#web-app-on-cloudflare) | $0 | $5 | `cf-account`, `gh-org` |
| [Container service](#container-service), the first in an environment | $30 | $39 | `aws-organization`, `cf-account`, `gh-org` |
| Container service, each one after that | $6 | $11 | The first one |
| [Postgres database](#postgres-database) | $14 | $15 | `aws-organization` |
| [Redis cache or job queue](#redis-cache-or-job-queue) | $10 | $20 | `aws-organization`, `cf-account` |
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

[The environment's stack](#an-environments-stack) builds it, with [`env-vpc`](../modules/env-vpc/README.md).

**Needs first:**

- [`aws-organization`](../modules/aws-organization/README.md): the environment's account
- [`cf-account`](../modules/cf-account/README.md): your domain, for the certificate and each service's address
- [`gh-org`](../modules/gh-org/README.md): the GitHub environment it deploys from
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

[The environment's stack](#an-environments-stack) builds it, with [`env-vpc`](../modules/env-vpc/README.md).

**Needs first:**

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

[The environment's stack](#an-environments-stack) builds it, with [`env-vpc`](../modules/env-vpc/README.md) and [`aws-ecs-platform`](../modules/aws-ecs-platform/README.md).

**Needs first:**

- [`aws-organization`](../modules/aws-organization/README.md): the environment's account
- [`cf-account`](../modules/cf-account/README.md): your domain, for the certificate and each service's address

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

## An environment's stack

The starter has a folder for each environment, `infra/envs/dev` and `infra/envs/prod`. Each one runs
[`env-stack`](../modules/env-stack/README.md), which reads `jumpstart.yaml` and builds what it lists for
that environment, in that environment's AWS account:

| You list | It builds |
| --- | --- |
| Any service, database or cache | [A network](#an-environments-network), which is free |
| A container service | The shared load balancer and cluster, a certificate, the service with its image registry and roles, and its address in Cloudflare |
| A database | Postgres, and its host, name and password in the services that name it |
| A cache | Redis, and its address in the services that name it |
| Nothing | Nothing. From the growth scale, a backup vault and plan |

To add a service:

1. Add the lines to `infra/jumpstart.yaml`. The pull request shows what will be built.
2. Merge it. Dev is built right away, and prod with [your next release](releases.md). The first one
   takes a while, mostly waiting for the certificate and the database.
3. Merge the code, with [its deploy workflow](dev-setup.md#ci). A deploy that starts before step 2 is done
   fails, so run it again by hand after.

The environment's AWS account has to exist first, so the first `foundation/aws-org` apply comes before
all of this. The `CLOUDFLARE_API_TOKEN` that applies `infra/` needs **DNS: Edit** and **Zone: Read** on your
domain, and `CLOUDFLARE_API_TOKEN_READONLY` needs **Read** of both. Check them on
[your API tokens](https://dash.cloudflare.com/profile/api-tokens).

**Another environment:** copy `infra/envs/dev` to a folder with the environment's name, and change the `key`
in its `backend.hcl`. If it deploys from release tags, `infra-apply.yml` says what to add there. **An older setup** gets the folders by running the setup guide's config script again,
or by copying them from [the starter](../starter/infra/envs).

**Your own resources** go in another file in the same folder, or in `infra/services/<service>/<env>`. The
stack's `network` output has the subnets they need.

### Addresses

| | Address | How visitors get there |
| --- | --- | --- |
| Prod | `api.acme.com` | Through Cloudflare. The load balancer accepts nobody else |
| Dev, and any environment with a name in its addresses | `api.dev.acme.com` | Straight to the load balancer, over HTTPS |

Dev goes without Cloudflare's proxy because
[its free certificate](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/limitations)
stops one level below your domain. A browser would refuse `api.dev.acme.com` through it. So dev has none of
Cloudflare's protection against attacks, and Cloudflare can't put a sign-in in front of it: a plan
that tries fails. Treat what runs there as public.

A service's address can't already be in use in Cloudflare. If it is, delete the old record on
[your DNS page](https://dash.cloudflare.com/?to=/:account/:zone/dns/records) before you merge.

## An environment's network

[`env-vpc`](../modules/env-vpc/README.md) builds a network for an environment, from its `cidr` and
`azs` in `jumpstart.yaml`. It is free, and nothing connects one environment's network to another's.
In each availability zone it has:

| Subnet | What runs there | From the internet | To the internet |
| --- | --- | --- | --- |
| Public | The load balancer, and containers | Only what a security group lets in: visitors to the load balancer, and nothing to containers | Yes |
| Private | Nothing by default. Containers in hub mode | No | No, or through the hub |
| Data | Postgres and Redis | No | No |

Containers run in the public subnets because private ones would need a NAT gateway, at about $33 a
month each. They accept traffic only from the load balancer.

A network's `cidr` can't change once it exists, so pick one that overlaps nothing you will want to
connect. Adding a zone later is fine.

With `network.mode: hub`, containers move to the private subnets and go out through a Transit Gateway.
Jumpstart has no module for the hub yet, so set `network.transit_gateway_id` to one of yours, shared with
the environments' accounts. Hub is the default at the enterprise scale: without a gateway, set
`network.mode: vpc`.
