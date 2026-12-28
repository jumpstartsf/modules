<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# env-stack

Builds [one environment](../../docs/golden-paths.md#an-environments-stack) from `jumpstart.yaml`: network, load balancer, containers, Postgres, Redis and backups, with the certificate and each service's address. It is what the starter's `infra/envs/<env>` runs.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$0, plus the services, databases and caches you list** a month.

| What | A month | Price |
| --- | --- | --- |
| Certificate | $0 | Free with a load balancer |
| Addresses in Cloudflare | $0 | Free |

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the environment's account
- [`cf-account`](../cf-account/README.md): your domain, for the certificate and each service's address
- With `network.mode: hub`, a Transit Gateway of your own. Jumpstart has no module for the hub yet

Only for some settings:

- [`aws-log-archive`](../aws-log-archive/README.md): where the network's and load balancer's logs go (on from growth)
- [`aws-backup`](../aws-backup/README.md): the backup account's vault, in `foundation/backup` (enterprise)

In order, with what those need: `aws-bootstrap`, `aws-organization`, `cf-account`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
