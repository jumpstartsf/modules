<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-alert-emails

Turns AWS alerts into [emails you can read](../../docs/monitoring.md#alert-emails), with a subject that says what happened. `aws-organization` and `aws-monitoring-hub` use it.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$0** a month.

| What | A month | Price |
| --- | --- | --- |
| Writing the emails | $0 | Free for about 800 alerts a month in an account, then $0.0001 each |

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

Nothing.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
