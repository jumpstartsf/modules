<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-organization

Your AWS accounts, the guardrails on them, a cost budget, an [alert for root sign-ins](../../docs/access-requests.md#the-root-user), and [monitoring access](../../docs/monitoring.md). Also a [sandbox account](../../docs/sandbox.md) per person (tested).

## Cost

**$0** a month.

What can add to it:

- `features.sandbox` (on from the startup scale): accounts and budgets are free, and what each person runs in theirs is billed. The $50 budget sends emails and doesn't stop spending
- `monitoring.enabled`: about $1 per million alerts forwarded

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-bootstrap`](../aws-bootstrap/README.md): its state bucket and CI roles
- More than AWS's 10 accounts, if environments, sandboxes and the rest pass that. [Ask AWS first](../../docs/sandbox.md#before-the-first-apply-the-account-limit)

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
