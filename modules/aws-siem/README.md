<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-siem

[Security alerts and person search](../../docs/siem.md) across AWS, GitHub, Google and Cloudflare.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$1 to $5** a month.

| What | A month | Price |
| --- | --- | --- |
| Functions, search table, logs and archive | $1 to $5 | An estimate for a small company |

What raises it:

- `logs.trail_data_events`: it then reads far more

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-log-archive`](../aws-log-archive/README.md): the logs it reads, and where it keeps its own
- [`aws-organization`](../aws-organization/README.md): `monitoring` on, because alerts reach you through Jumpstart's app
- The SIEM add-on, turned on from Jumpstart's app
- Your [GitHub access app](../../docs/github-access.md), which lets it read who is in your GitHub organization
- The startup scale or above, or `logs.org_trail` on. Without the trail it sees nothing from AWS

In order, with what those need: `aws-bootstrap`, `aws-organization`, `aws-log-archive`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
