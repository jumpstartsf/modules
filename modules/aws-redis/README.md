<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-redis

A private, encrypted [Redis](../../docs/dev-setup.md#redis) cache or job queue, as Valkey on ElastiCache.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$10 in dev, $20 in prod** a month.

| What | A month | Price |
| --- | --- | --- |
| cache.t4g.micro nodes | $9.34 in dev, $18.69 in prod | $0.0128 an hour each. One in dev, two in protected environments |
| Password and address secrets | $0.80 | $0.40 a secret |
| Memory alarm | $0.10 | $0.10 each. The first 10 are free |

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- `env-vpc` (not built yet): private subnets in two availability zones
- [`aws-ecs-platform`](../aws-ecs-platform/README.md): where its memory alarm goes

**`env-vpc` isn't built yet.** Until it is, this module only works with a network of your own.

In order, with what those need: `aws-bootstrap`, `aws-organization`, `env-vpc`, `cf-account`, `aws-ecs-platform`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
