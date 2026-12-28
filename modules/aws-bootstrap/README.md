<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-bootstrap

The first step: where Terraform keeps its state, and how CI signs in without stored keys.

## Cost

**Under $1** a month.

| What | A month | Price |
| --- | --- | --- |
| State bucket | $0.10 | A few cents of S3 storage and requests |

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- An AWS account to be the management account, and an admin to apply this once by hand
- The GitHub repo that holds `infra/`

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
