<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# gh-org

Your GitHub organization: members, teams, repos, branch and release rules, and deployment environments.

## Cost

**$0, plus $4 a person on GitHub Team ($0 on Free)** a month.

What can add to it:

- GitHub Team is $4 a person and Enterprise $21. Free can't protect `main` in private repos ([GitHub plans](../../docs/github-plans.md))

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the account IDs each deployment environment uses
- A GitHub organization, and your [GitHub access app](../../docs/github-access.md), $1 a month. The setup guide creates it with you

In order, with what those need: `aws-bootstrap`, `aws-organization`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
