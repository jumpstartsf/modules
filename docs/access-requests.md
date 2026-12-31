# Access requests and grants

Give people the access they need, for as long as they need it. Everything a
person can reach in AWS, GitHub, Cloudflare and Google comes from
`infra/jumpstart.yaml`: standing access from their teams, and temporary access
from a **grant**, one line that names a person, a role and an end date. The
right team approves the grant in a pull request, merging gives the access, and
it goes away by itself when the date passes.

Use a grant when someone needs to:

- fix something in production today
- run a one-off database or billing task
- administer GitHub, Cloudflare or Google for a day

## Changes that need an admin

The `access / approval` check also covers standing access. An admin has to approve
a pull request that:

- adds or reactivates a person, adds them to a team or changes their GitHub account
- changes any setting that can give access, such as `access`, `access_policy`, `aws`,
  `github` or `cloudflare`
- changes a stack's code in `infra/`, or anything in `.github/`

It never counts the approval of someone who gets access by the change, unless every
admin does. Taking access away needs nobody's approval there, and neither does a
change to `services`, `databases`, `caches`, `sites`, `tunnels`, `golden_paths`,
`network` or `tags`. Your branch rules still ask for one review.

An admin is an active person in one of the `github.owners` teams. If you are the only
one, GitHub doesn't let you approve your own pull request, so submit a review of the
latest commit that says `approve access`.

## What each AWS role can read

| Role | Sees | In production |
| --- | --- | --- |
| `readonly` | Every setting, metric and alarm. No files, tables, logs or secrets | Always, for engineers and ops |
| `data` | Also files, tables and logs, which can hold customer data. No secrets | Always, for admins. Others with a grant that an admin approves, for up to 7 days |
| `audit` | Settings, files and logs. No secrets. For the security account, where the audit logs are | No |
| `view` | What `readonly` sees, and the bill | No |

`developer` and `admin` can read everything in the accounts they are for. To let a team
read more or less, change the role's `policies` under `aws.roles`. To make admins ask for a
grant too, set `prod: readonly` for `admin` under `access`.

## Strict access

New setups start with `strict: true` in `jumpstart.yaml`:

| | With `strict` | Without |
| --- | --- | --- |
| Any grant on the `mgmt`, `security` or `shared` accounts | An admin approves it, for one day | Up to 30 days, and ops can approve roles other than `admin` |
| `ops` in Cloudflare | Reads. Admin through a grant | Admin |
| Who creates a release tag when there is no GitHub access app | Organization owners | Anyone with write access |
| What can use the AWS roles that apply changes | Only Jumpstart's apply workflow | Any job of the `infra` environment |
| What a release signs in to the management account as | A role that reaches only its environments' state | The role that manages the organization |

What you set yourself in `jumpstart.yaml` always wins. To give ops an internal app,
list `teams: [ops]` on it.

A setup from before `strict` keeps working as it was until you turn it on. Check three
things first, so nothing is locked out:

1. The `prod` job of `infra-apply.yml` passes
   `role_name: aws-mgmt-terraform-release-role`, as the
   [starter's](../starter/.github/workflows/infra-apply.yml) does. The role is there
   once the bootstrap stack has applied.
2. Your apply jobs call Jumpstart's `terraform-apply.yml` at a release, such as `@v1`.
   If you run a copy, list it under `ci.apply_workflows`.
3. No open grant on those accounts lasts longer than a day.

## Sign-in names

The AWS access portal lists each choice by its permission set's name, and AWS has no
separate display name. `friendly_sign_in` makes those names say what they are:

```yaml
aws:
  friendly_sign_in: true
```

| Without | With |
| --- | --- |
| `aws-prod-readonly-ps` | `Prod-RO` |
| `aws-prod-data-ps` | `Prod-Admin-RO` |
| `aws-prod-admin-ps` | `Prod-Temporary-Admin` |
| `aws-dev-developer-ps` | `Dev-Developer` |
| `aws-mgmt-view-ps` | `Management-RO` |
| `aws-mgmt-admin-ps` | `Management-Temporary-Admin` |

The first part is the environment or account, and the rest is the role's `display` under
`aws.roles`. AWS allows no spaces, and 32 characters at most. **RO** is
read-only: `Prod-RO` shows settings, and `Prod-Admin-RO`, which admins always have, also
shows files, tables and logs. **Temporary admin** is the
admin that only a grant gives. Google groups and grants keep their names.

New setups start with it on. AWS can't rename a permission set, so turning it on later
makes new ones and deletes the old:

1. The apply stops at the deletions. Run `infra-apply` by hand with `allow_destroy`.
2. Everyone signs in to AWS again.
3. Command line profiles need the new name in `sso_role_name`, and saved links from the
   portal need replacing.

Turn it on when nobody is in the middle of work in AWS. CI signs in another way, so it
keeps working throughout.

## The AWS management account

This account controls all your others, so almost nobody should be in it. Put one or two
people on the `org-admins` team, next to the teams they're already on:

```yaml
people:
  - { email: lee@acme.com, given_name: Lee, family_name: Chen, github: leechen, teams: [admin, org-admins] }
```

| | Who | How long |
| --- | --- | --- |
| Look | `org-admins`, through the AWS access portal | Always. Settings and the bill, but no file contents, because the account's storage holds Terraform's state |
| Change something | An org admin with a grant for `mgmt` / `admin` | Up to a day, in sessions of an hour |
| Emergency | Whoever holds the root user's security keys | Only when the access portal, Google or CI is broken, or for [the few tasks AWS keeps for root](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_root-user.html) |

Once someone is on `org-admins`, nobody else can get admin there. With `strict`, a team's
standing access to the account is `view` or `billing` and nothing more.

### If CI is broken

A grant needs CI to apply it. One that is already applied keeps working. Without one, someone
with the root user's security keys can still get into production:

1. Sign in to the management account as the root user. The alert below arrives, as it should.
2. In [IAM Identity Center](https://console.aws.amazon.com/singlesignon/home), open
   **Groups**, then `aws-<env>-admin`, and add yourself.
3. Sign in through the AWS access portal and pick `Prod-Temporary-Admin`
   (`aws-prod-admin-ps` without [friendly names](#sign-in-names)).
4. When you're done, take yourself out of the group. An apply doesn't, because it only knows
   the members it added. Until then the [nightly check](drift.md) lists you.

If the access portal or Google is down too, the root user can make a temporary IAM user in the
management account that switches to `OrganizationAccountAccessRole` in the production account.
The root user [can't switch roles itself](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_use_switch-role-console.html).
Delete that user afterwards. Try both ways once a year, when you test the root user's sign-in.

### The root user

You need it once, to run Jumpstart's setup script in a new account. Then lock it away:

1. [Register two security keys](https://console.aws.amazon.com/iam/home#/security_credentials)
   on it, and keep them in different places.
2. Keep its password in a password manager that doesn't depend on this AWS account.
3. On the same page, check that it has no access keys.
4. Send its email address to more than one person.
5. Sign in with it twice a year, to know that it works and that the alert below arrives.

Every root sign-in to the management account sends an email within minutes. It goes to the
account's root address, or to whoever you list:

```yaml
aws:
  root_signin_alert:
    emails: [team-admin@acme.com]
```

The [email](monitoring.md#alert-emails) says when, from which address and browser, and whether
MFA was used. Each address gets one email from AWS to confirm first. With [monitoring](monitoring.md) on,
Jumpstart is told too. The alert needs a CloudTrail trail that covers the account and every
region. The organization's does, and without one Jumpstart keeps a trail for this account
alone, for about $0.10 a month (`features.logs.mgmt_trail`).

## A grant line

```yaml
grants:
  - { person: kim@acme.com, system: aws, scope: prod, role: admin, expires: "2026-12-07", ticket: OPS-12 }
```

Keep each grant on one line. `system` defaults to `aws`. `expires` is the last
day the grant counts (UTC). `ticket` is required: a ticket ID, or any short
reason.

| system | scope | role | What it gives |
| --- | --- | --- | --- |
| `aws` | an environment, `shared`, `security` or `mgmt` | a key of `aws.roles`: `admin`, `developer`, `readonly`, `data`, `audit`, `billing`, `view` | That role in every account of the scope. [`admin` in `mgmt`](#the-aws-management-account) is for `org-admins` |
| `github` | a key of `github.repos`, or `org` for every managed repo | `read`, `triage`, `write`, `maintain`, `admin` | Access to the repo at that level. The person needs `github:` in `people` |
| `github` | `org` | `owner` | Organization owner |
| `cloudflare` | `shared` | a key of `cloudflare.roles`: `admin`, `readonly`, `apps` | The dashboard roles and internal apps that role allows |
| `google` | `org` | a key of `identity.admin_roles`: `super-admin`, `groups-admin`, `user-admin`, `help-desk`, `services-admin` | That Google admin role |

## Asking for access

1. Sign in to the access portal and pick what you need. The portal opens an
   issue in your infra repo.
2. A workflow turns the issue into a pull request that adds one grant line, and
   comments with the link. If it can't, the comment says why. You can also open
   the pull request yourself.
3. The `access / approval` check passes once enough people from the approving
   teams have approved the latest commit. Nobody can approve their own access, unless
   there is nobody else who could. Then they approve it themselves, or, on a pull request
   of their own, submit a review of the latest commit that says `approve access`.
4. Merge it. A push that changes only people and grants applies just the access
   stacks, so the access usually works within a few minutes.
5. When the grant expires, the next apply removes the access. The nightly run
   does it at the latest, and a weekly pull request tidies up old lines.

To extend a grant, change `expires` on its line and get it approved again.

## Who approves, and for how long

`access_policy` is an ordered list, and the first rule that matches a grant's
system, scope and role wins. A grant no rule matches is refused. Your own list
replaces the default one as a whole.

| Field | Meaning |
| --- | --- |
| `system`, `scope`, `role` | What the rule matches. `"*"` matches anything, and `scope: protected` any environment with `protected: true` |
| `approvers` | Teams (as in `access`, without `team-`) whose members may approve |
| `approvals` | How many of them must approve. Default 1 |
| `max_days` | How far ahead `expires` may be |

The defaults, in order. With [`strict`](#strict-access), three rules come first: any
role in `mgmt`, `security` or `shared` takes an admin and lasts one day.

| system | scope | role | approvers | max_days |
| --- | --- | --- | --- | --- |
| aws | protected | admin | admin | 1 |
| aws | mgmt | admin | admin | 1 |
| aws | * | admin | admin | 7 |
| aws | protected | data | admin | 7 |
| aws | protected | * | admin | 30 |
| aws | * | * | ops, admin | 30 |
| github | org | owner | admin | 1 |
| github | * | admin | admin | 7 |
| github | * | * | ops, admin | 30 |
| cloudflare | * | admin | admin | 7 |
| cloudflare | * | * | ops, admin | 90 |
| google | * | super-admin | admin | 1 |
| google | * | * | admin | 7 |

## How it's protected

- **The rules come from `main`.** A pull request can't loosen the policy and
  approve itself in one go.
- **Approvals count on the latest commit only.** Pushing after an approval
  resets it, and a dismissed approval stops counting.
- **Every grant is checked again before it's applied.** One that reached `main`
  without the right approval stops the apply.
- **The app that opens the pull request can only propose.** It works on this one repo,
  and nothing changes until the right people approve. A script reads the request, with no
  AI model, and only on `main` can a workflow ask your GitHub access app to open one.
- **Only admins can change the checks and the stacks.** `CODEOWNERS` gives `/.github/`
  and the code in `/infra/` to `team-admin`.
- **Old runs can't bring access back.** Running an old apply again stops when `infra/`
  has changed since.

## Good to know

- Expiry is by day, in UTC. A grant that ends on the 7th lasts until the first
  apply on the 8th, and an AWS session that is already open lasts until it runs out: an
  hour at most for admin in the management account and in protected environments.
- Grants that were there before you turned the check on have no approving pull
  request, so the first apply stops on them. Remove them, or ask for them again.
- Applies stop before destroying anything, but removing access is always
  allowed. The run's summary lists it under "removes access".

## Setting it up

You need the starter's `infra-access.yml`, `access-request.yml` and
`infra-access-cleanup.yml` workflows, the access portal, and the
`access / approval` required check, which the github stack adds. Your [GitHub access app](github-access.md)
opens the pull requests, from the `access` environment, which the github stack creates and
only `main` can use. On GitHub Free, pass `environment: ""`. The one variable to set is
`ACCESS_PORTAL_BOT`, that app's bot login, because the portal files the requests through it
too. The portal has no GitHub key: it signs in to your AWS with the certificate in
`cloudflare.access_portal.certificate`, and may call one function that reads
`jumpstart.yaml` and files requests. Jumpstart's onboarding covers all of it.
