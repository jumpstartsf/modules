<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-monitoring-hub

One place to watch [several AWS organizations](../../docs/monitoring.md#the-monitoring-hub).

## Cost

**$1, plus use** a month.

| What | A month | Price |
| --- | --- | --- |
| Encryption key for alerts | $1.00 | $1 a key |
| Alerts from other organizations | By use | About $1 per million |
| Key that signs as a GitHub App | $0 | Off by default, then $1 a month |

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the account that holds the hub

In order, with what those need: `aws-bootstrap`, `aws-organization`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
