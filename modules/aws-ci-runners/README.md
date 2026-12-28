<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-ci-runners

[CI jobs on AWS CodeBuild](../../docs/runners.md#turning-on-codebuild-hybrid).

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**By use** a month.

| What | A month | Price |
| --- | --- | --- |
| Build minutes | By use | $0.0006 a minute, a tenth of GitHub's $0.006 |
| Logs | By use | $0.50 per GB written, after 5 GB free |

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the shared-ci account it runs in
- [`gh-org`](../gh-org/README.md): tells each repo to use it
- `ci.runners.package: hybrid`, and someone to approve the GitHub connection in the AWS console

In order, with what those need: `aws-bootstrap`, `aws-organization`, `gh-org`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
