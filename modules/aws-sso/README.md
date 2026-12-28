<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-sso

Who can sign in to which AWS account, and what they can do there.

## Cost

**$0** a month.

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the accounts people sign in to
- [`gws-identity`](../gws-identity/README.md): people sign in with Google
- IAM Identity Center turned on by hand, with Google as its identity source

In order, with what those need: `aws-bootstrap`, `aws-organization`, `gws-identity`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
