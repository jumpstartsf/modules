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
2. Claude turns the issue into a pull request that adds one grant line, and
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

The defaults, in order:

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
- **Claude can only propose.** It can open a pull request on this one repo, and
  nothing changes until the right people approve it.
- **Only admins can change the checks.** `CODEOWNERS` gives `/.github/` to
  `team-admin`.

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
the variables and secrets it needs at the top. Jumpstart's onboarding covers all
of it.
