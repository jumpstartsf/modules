<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-security-services

[GuardDuty](../../docs/soc2.md#guardduty) threat detection in every account and region.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$2 to $10** a month.

| What | A month | Price |
| --- | --- | --- |
| GuardDuty | $2 to $10 | An estimate for a small company, after a 30-day free trial. $4 per million CloudTrail events and $1 per GB of network and DNS logs. Off on the free scale |

What raises it:

- `security.guardduty_protections`: each extra plan is billed on its own

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the accounts it watches, and security-audit, which runs it

In order, with what those need: `aws-bootstrap`, `aws-organization`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
