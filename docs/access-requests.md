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

## Strict access

New setups start with `strict: true` in `jumpstart.yaml`:

| | With `strict` | Without |
| --- | --- | --- |
| Any grant on the `mgmt`, `security` or `shared` accounts | An admin approves it, for one day | Up to 30 days, and ops can approve roles other than `admin` |
| `ops` in Cloudflare | Reads. Admin through a grant | Admin |
| Who creates a release tag when there is no release app | Organization owners | Anyone with write access |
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
| `aws` | an environment, `shared`, `security` or `mgmt` | a key of `aws.roles`: `admin`, `developer`, `readonly`, `audit`, `billing` | That role in every account of the scope |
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
   teams have approved the latest commit. Nobody can approve their own access.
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
  AI model, and only on `main` can a workflow use the app's key.
- **Only admins can change the checks and the stacks.** `CODEOWNERS` gives `/.github/`
  and the code in `/infra/` to `team-admin`.
- **Old runs can't bring access back.** Running an old apply again stops when `infra/`
  has changed since.

## Good to know

- Expiry is by day, in UTC. A grant that ends on the 7th lasts until the first
  apply on the 8th.
- Grants that were there before you turned the check on have no approving pull
  request, so the first apply stops on them. Remove them, or ask for them again.
- Applies stop before destroying anything, but removing access is always
  allowed. The run's summary lists it under "removes access".

## Setting it up

You need the starter's `infra-access.yml`, `access-request.yml` and
`infra-access-cleanup.yml` workflows, the access portal, and the
`access / approval` required check, which the github stack adds. Each workflow lists
the variables and secrets it needs at the top. Save `ACCESS_AGENT_APP_KEY` in the
`access` environment, which the github stack creates and only `main` can use. On GitHub
Free, save it as a repository secret and pass `environment: ""`. When an admin leaves,
make a new key for the app and delete the old one. Jumpstart's onboarding covers all
of it.
