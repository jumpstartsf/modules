<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-log-archive

A locked archive of every audit log, and the [SOC 2 evidence locker](../../docs/soc2.md#the-evidence-locker).

## Cost

**$1 to $3** a month.

| What | A month | Price |
| --- | --- | --- |
| Log storage | $1 to $3 | An estimate for a small company. About $0.10 on the free scale, which logs the management account only |
| CloudTrail | $0 | The first copy of management events is free. Calls to the GitHub access functions cost $0.10 per 100,000 |

What raises it:

- `logs.trail_data_events` (enterprise): $0.10 per 100,000 S3 reads and writes
- `logs.flow_logs` and `logs.alb_access_logs` (growth): by the GB

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the security-audit account that holds the logs

In order, with what those need: `aws-bootstrap`, `aws-organization`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
