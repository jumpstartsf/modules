<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-ecs-platform

An environment's container cluster and its shared HTTPS load balancer.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$24 in dev, $27 in prod, plus use** a month.

| What | A month | Price |
| --- | --- | --- |
| Load balancer | $16.43 | $0.0225 an hour |
| Its public addresses | $7.30 in dev, $10.95 in prod | $3.65 each, one per availability zone |
| Traffic | By use | $0.008 per load balancer unit an hour. Cents for a small app, and at most $6 a month while it fits in one unit |
| Metrics | $0 | Free while Container Insights is off |
| Firewall | $0 | Off until enterprise |

What raises it:

- `service.container_insights` (growth): paid per metric
- `service.waf` (enterprise): about $8 a month, and $0.60 per million requests

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- `env-vpc` (not built yet): public subnets for the load balancer
- [`aws-organization`](../aws-organization/README.md): the environment's account
- [`cf-account`](../cf-account/README.md): your domain, for the certificate and each service's address
- A free ACM certificate for `*.<your domain>`

**`env-vpc` isn't built yet.** Until it is, this module only works with a network of your own.

Only for some settings:

- [`aws-log-archive`](../aws-log-archive/README.md): load balancer logs (`logs.alb_access_logs`, on from growth)

In order, with what those need: `aws-bootstrap`, `aws-organization`, `env-vpc`, `cf-account`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
