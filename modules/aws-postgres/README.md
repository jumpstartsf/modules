<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-postgres

A private, encrypted Postgres database on RDS or Aurora Serverless.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$14 in dev, $15 in prod, plus use** a month.

| What | A month | Price |
| --- | --- | --- |
| One db.t4g.micro | $11.68 | $0.016 an hour |
| 20 GB of storage | $2.30 | $0.115 per GB. Grows on its own up to 100 GB |
| Password secret | $0.40 | $0.40 a secret |
| Encryption key | $0 in dev, $1.00 in prod | $1 a key, in protected environments |
| Aurora instead | By use | `mode: aurora-serverless` is $0.12 per capacity unit an hour, so at least $44 a month in prod. In dev it pauses at $0 when idle. Storage is $0.10 per GB |

What raises it:

- `database.multi_az` (growth): a standby doubles the first two lines, $14 more
- `database.readers` (1 on enterprise): $14 more for each
- `size`: the next one up, db.t4g.small, is twice the price

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- `env-vpc` (not built yet): private subnets in two availability zones
- [`aws-organization`](../aws-organization/README.md): the environment's account

**`env-vpc` isn't built yet.** Until it is, this module only works with a network of your own.

In order, with what those need: `aws-bootstrap`, `aws-organization`, `env-vpc`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
