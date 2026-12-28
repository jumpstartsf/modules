<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-ecs-service

One service: its image registry, load balancer rule, autoscaling, alarms and deploys, with blue-green or canary if you want them.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$6 in dev, $11 in prod, plus use** a month.

| What | A month | Price |
| --- | --- | --- |
| One 0.25 vCPU and 0.5 GB container | $2.19 in dev, $7.21 in prod | Fargate on ARM. Dev runs on Spot, whose price moves |
| Its public address | $3.65 | $0.005 an hour for each container |
| Alarms | $0.40 | $0.10 each, two for errors and two for scaling. The first 10 are free |
| Logs | By use | $0.50 per GB written, after 5 GB free |
| Images | By use | $0.10 per GB a month |

What raises it:

- Each extra container costs the first two lines again. The default is 1, and up to 2 under load
- `service.min_tasks`: 2 in prod on growth, 3 on enterprise

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-ecs-platform`](../aws-ecs-platform/README.md): the cluster and load balancer it runs behind
- `env-vpc` (not built yet): subnets for its containers
- [`aws-organization`](../aws-organization/README.md): the permissions boundary its role carries
- [`gh-org`](../gh-org/README.md): the GitHub environment it deploys from
- A Dockerfile whose app answers `/healthz`. The [samples](../../starter/samples) have one

**`env-vpc` isn't built yet.** Until it is, this module only works with a network of your own.

Only for some settings:

- [`aws-postgres`](../aws-postgres/README.md): a service with `database`
- [`aws-redis`](../aws-redis/README.md): a service with `cache`

In order, with what those need: `aws-bootstrap`, `aws-organization`, `env-vpc`, `cf-account`, `aws-ecs-platform`, `gh-org`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
