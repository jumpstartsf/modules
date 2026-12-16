# Access requests and grants

Everything a person can hold in AWS, GitHub, Cloudflare and Google comes from
`infra/jumpstart.yaml`: standing access from their teams (`access`), and
time-boxed access from one line each under `grants`. A request is a PR that
adds a grant line; the right team approves it; merge and apply do the rest,
and the first apply after the expiry day takes it away again.

## A grant line

```yaml
grants:
  - { person: kim@acme.com, system: aws, scope: prod, role: admin, expires: "2026-12-07", ticket: OPS-12 }
```

One flow-style line per grant, so a diff, a blame and an approval all point at
exactly one grant. `system` defaults to `aws`. `expires` is the last day the
grant counts (UTC). `ticket` is required free text: a ticket ID, or the
portal's request ID.

| system | scope | role | What it gives |
| --- | --- | --- | --- |
| `aws` | an environment, `shared`, `security` or `mgmt` (scopes that have accounts) | a key of `aws.roles`: `admin`, `developer`, `readonly`, `audit`, `billing` | Membership of the `aws-<scope>-<role>` group, so the `aws-<scope>-<role>-ps` permission set in every account of that scope |
| `github` | a key of `github.repos`, or `org` for every managed repo | `read`, `triage`, `write`, `maintain`, `admin` | Direct access to the repo(s) at that level. The person needs `github:` in `people` |
| `github` | `org` | `owner` | Organization owner |
| `cloudflare` | `shared` | a key of `cloudflare.roles`: `admin`, `readonly`, `apps` | Membership of `cf-shared-<role>`: the dashboard roles in `cloudflare.roles.<role>.account_roles` and every Access app that allows the group |
| `google` | `org` | a key of `identity.admin_roles`: `super-admin`, `groups-admin`, `user-admin`, `help-desk`, `services-admin` | That Google admin role, assigned to the person |

## The access policy

`access_policy` says who approves a grant and how long it may run. It is an
ordered list, and the first rule that matches the grant's system, scope and
role wins. Each of the three is an exact value or `"*"`; `scope: protected`
matches any environment with `protected: true`. A grant no rule matches is
refused. A client's `access_policy` replaces Jumpstart's list as a whole.

| Field | Meaning |
| --- | --- |
| `system`, `scope`, `role` | What the rule matches |
| `approvers` | Teams (as in `access`, without `team-`) whose members may approve |
| `approvals` | How many of them must approve. Default 1 |
| `max_days` | The latest `expires` is the UTC date today plus this many days |

The grantee never counts as an approver, even if they are in an approving
team. Jumpstart's defaults, in order:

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

The config module checks every grant against the policy on each plan (known
person, valid scope and role, a matching rule, expiry within `max_days`), and
its `access` output lists each grant with its rule and the GitHub logins
allowed to approve it.

## From request to access

1. The person signs in to the access portal (`apps/access-portal`) through
   Cloudflare Access and picks a target from the catalog (the config's
   `access.catalog`). The portal files the request, as its own GitHub App,
   as an issue labelled `access-request` with a fenced `yaml access-request`
   block. The requester in that block is the signed-in email, never typed.
2. `access-request.yml` in the client repo runs only for issues that app
   opened. The agent, following the `jumpstart-access-request` skill (shipped
   in `reusable-workflows/skills/`), adds or extends one grant line, opens a
   PR labelled `access-request` with the request ID in its body, and leaves
   one comment on the issue: the PR link, or why nothing was opened. It
   decides nothing; its script refuses unknown people, inactive people and
   GitHub grants for people without a GitHub username, and the config checks
   the rest on plan.
3. The `access / approval` check passes once enough people from the rule's
   approving teams, other than the grantee, have approved the PR's latest
   commit. It is a required check on the infra repo, and reruns on every
   review.
4. On merge, apply checks every active grant again from `main`: the commit that
   last changed its line must come from a PR the right people approved, or the
   apply stops before Terraform runs.
5. The first apply after `expires` drops the access. A weekly job opens a PR
   that deletes expired lines.

## Fast apply for access changes

When a push to `main` changes only `infra/jumpstart.yaml`, and only inside
`people` and `grants`, `infra-apply` applies just the stacks that hold access:
`foundation/identity`, `foundation/aws-sso`, `foundation/github` and
`foundation/cloudflare`. A granted person usually has access within a few
minutes of the merge. Any other change runs the full apply. `infra-nightly`
runs the same approval check and re-applies those four stacks every night, so
a lapsed grant goes away even on days nobody merges.

## Removing access passes the destroy guard

The apply stops on any plan that destroys something, except these types,
whose removal only takes access away: `aws_identitystore_group_membership`,
`aws_identitystore_user`, `aws_ssoadmin_account_assignment`,
`googleworkspace_group_members`, `googleworkspace_role_assignment`,
`github_membership`, `github_team_members` and `cloudflare_account_member`.
The job summary lists them under "removes access". The list is the
`access_removal_types` input of `terraform-apply.yml`.

## What protects this, and the limits

- **The policy comes from the base branch.** The check renders the PR's
  grants against `main`'s `people`, `access` and `access_policy`, so a PR
  can't add its author to an approving team or loosen the policy and approve
  itself in one go. Changes to those need a normal reviewed PR.
- **Approvals count on the latest commit only.** Pushing after an approval
  resets it, and a dismissed approval stops counting.
- **Main is checked again before apply.** A grant pushed straight to `main`,
  or merged by an admin past the required check, fails the apply.
- **The agent is not trusted.** It runs with a token that can open PRs on one
  repo and nothing else, and treats the justification as quoted text. Even a
  wrong PR changes nothing until the right people approve it.
- **Required checks are matched by name.** A workflow in the same repo could
  report a check named `access / approval`. The re-check from `main` before
  apply is the real gate, and `/.github/` is owned by `team-admin` in
  CODEOWNERS so nobody else can add such a workflow.
- **Grants that existed before the check was turned on** have no approving
  PR. The first apply after it stops on them: re-add each through the portal,
  or remove it.
- **Expiry is by day, in UTC.** A grant that ends on the 7th lasts until the
  first apply on the 8th (UTC), which is the nightly run at the latest.

## Setting it up

Jumpstart's onboarding runbook, steps 13 to 16, covers the GitHub and Cloudflare
stacks, the required check, the portal and its agent app, and the first apply.
