# Drift and unmanaged resources

Your infrastructure should be what your code says. Every night
`infra-nightly.yml` checks that it is, and opens a GitHub issue in your infra
repo when it finds:

- **Something changed outside Terraform.** Someone edited or deleted a resource
  by hand. The next apply would put it back.
- **Something Terraform doesn't manage.** It exists in AWS, GitHub, Cloudflare or
  Google, but no Terraform state knows it.

The issue is assigned to your admins, so GitHub emails them. It says who did it
and when, where AWS's CloudTrail knows. There is one issue: it's updated each
night, a comment says what is new, and it closes by itself once nothing is left.
Jumpstart's app shows the same list under Delivery and raises an alert.

The nightly run also turns red when something was changed outside Terraform, or
when a plan fails. Unmanaged resources only open the issue.

## What to do about a finding

| It is | To keep it | To undo it |
| --- | --- | --- |
| Changed outside Terraform | Write the change into the code, in a pull request | Run [`infra-apply`](releases.md) by hand on `main` |
| Not managed | Add it to the code with an [`import` block](https://developer.hashicorp.com/terraform/language/import) | Delete it where it was made |
| Fine as it is | [Leave it out](#settings) of the check | |

**Merged but not applied** is code that is on `main` and not live yet. The app
lists it from the first night; the issue does after a week.

## Settings

In `infra/jumpstart.yaml`. These are the defaults:

```yaml
drift:
  unmanaged: true     # false: only changes to what Terraform manages
  notify: [admin]     # teams whose members the issue is assigned to
  ignore: []
```

To leave something out, name it as the issue shows it, and say why. `*` matches
anything.

```yaml
drift:
  ignore:
    - { resource: "aws_s3_bucket/legacy-*", reason: "Moves to the new account in March" }
    - resource: "foundation/cloudflare:module.pages.*"
      attributes: [deployment_configs]     # only changes to these
      reason: "The app sets its own variables"
```

GitHub assigns an issue to at most ten people, and only to those with access to
the infra repo.

## What is checked

**Changes** cover everything your stacks manage: the check is a Terraform plan of
each one, dev and foundation against `main` and production against the latest
release.

**Unmanaged resources** are looked for in:

- **AWS:** every account but people's [sandboxes](sandbox.md), in your allowed
  regions. About 60 kinds: networks, servers, databases, storage, queues,
  functions, secrets, keys, alarms, and IAM users, roles, policies and what is
  attached to them. Also accounts that aren't in your organization's code.
  In IAM Identity Center: groups, permission sets, people added by hand to one of
  Jumpstart's groups, and accounts given to someone by hand.
- **GitHub:** repositories, teams, members, outside collaborators, deploy keys
  and branch rules.
- **Cloudflare:** domains and their DNS records, Pages, Workers, storage, tunnels,
  Access and members.
- **Google:** users and groups in your domain. Someone added by hand to one of
  Jumpstart's groups counts as a change instead, also in a group that should be
  empty.

What AWS or another service makes for itself is left out: default networks,
service roles, log groups under `/aws/`, and what a CloudFormation stack made
(the stack itself is listed).

Limits:

- A region you don't allow isn't looked at. The guardrails already block them in
  every account but the management account.
- CloudTrail's lookup goes back 90 days, so an older resource has no name next
  to it. GitHub, Cloudflare and Google findings have none.
- A system whose read-only credentials the nightly run doesn't have is left out.
  What it couldn't read is listed at the end of the issue.
- In a public infra repo no issue is opened, because anyone could read it. The
  run still turns red for changes made outside Terraform.
- It runs once a night. To check now, run `infra-nightly` by hand from the
  Actions tab.

The check reads with the same read-only roles and tokens as a pull request's plan.
It writes nothing but the issue, and names only, never values.

## Adding it to an older infra repo

New repos have it. In yours, open `.github/workflows/infra-nightly.yml`:

1. In the `drift` and `drift-prod` jobs, replace `fail_on_changes: true` with
   `keep_changes: true`.
2. Copy the `drift-report` job from the
   [starter](../starter/.github/workflows/infra-nightly.yml). If your `drift` job
   sets the two `gcp_` inputs, set them here too.
