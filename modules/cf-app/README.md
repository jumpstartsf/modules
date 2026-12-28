<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# cf-app

[Web apps with an API and a database](../../docs/cloudflare-apps.md) on Cloudflare Workers and D1, in every environment, with optional Google sign-in.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$0 in dev, $5 in prod** a month.

| What | A month | Price |
| --- | --- | --- |
| Workers Paid, once for the whole account | $0 in dev, $5.00 in prod | $5 a month for all your apps, with 10 million requests, 30 million ms of CPU and 25 billion database rows read. $0 on the Free plan, which returns errors past 100,000 requests a day |

What raises it:

- Past what the $5 includes: $0.30 a million requests, $0.02 a million ms of CPU, $0.75 a GB of database over 5 GB. 30 million requests a month come to about $13
- A database holds 10 GB and an app 128 MB of memory on any plan. [When to move up](../../docs/cloudflare-apps.md#when-to-move-up)

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`cf-account`](../cf-account/README.md): your domain, and Google sign-in for dev and internal apps
- [`gh-org`](../gh-org/README.md): the environments each app deploys from
- [A Cloudflare key for deploys](../../docs/cloudflare-apps.md#set-it-up), in the repo's `dev` and `prod` environments
- Workers Scripts and D1 on the Cloudflare key that applies `infra/`

In order, with what those need: `aws-bootstrap`, `cf-account`, `aws-organization`, `gh-org`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
