# Sandbox accounts

Give each engineer an AWS account of their own to try things in, with a monthly
budget that emails them and a nightly cleanup of what they left behind. A
mistake there can't touch dev or production, because nothing in a sandbox can
join their networks.

Use one to try a new AWS service, test a Terraform change by hand, or build a
throwaway demo. What works goes to dev through a pull request.

A sandbox is called `<prefix>-sandbox-<name>`, and only its owner can sign in to
it. It's in the AWS access portal next to dev, as `Sandbox-Developer`
(`aws-sandbox-developer-ps` without [friendly names](access-requests.md#sign-in-names)),
with the same rights engineers have in dev. Your organization's guardrails
apply, allowed regions included.

## Budgets

| When | Who gets an email |
| --- | --- |
| Spend passes 50% and 80% of the budget (`alert_percents`) | The owner |
| Spend passes 100% | The owner and the management account's root address |

- **Nothing stops spending.** A budget only sends emails. Someone has to delete
  what is running, or the [cleanup](#cleanup) does when it's old.
- **Emails come late.** AWS refreshes billing data [at least once a
  day](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html),
  so a large mistake can run for a day before anyone hears of it.
- Budgets work with AWS credits too, and are
  [free](https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/). So
  are the accounts; you pay for what runs in them.

## Cleanup

Everything in a sandbox, in every allowed region, is deleted 14 days after the
cleanup first saw it. It runs every night, from `sandbox-cleanup.yml` in your
infra repo.

- **A warning comes first.** Three days ahead, a GitHub issue assigned to the
  owner lists what goes and when. It's updated each night and closes by itself.
  Nothing is deleted without a warning.
- **To keep something**, tag it `jumpstart:keep-until` with a date, such as
  `2027-01-31`, at most 90 days ahead. Tag what it needs too, such as its role
  or bucket. The warning comes again when the date nears; move the date to keep
  it longer.
- **Some things go together.** A CloudFormation stack is deleted as a whole, 14
  days after its newest part appeared, and a tag on any part keeps all of it. A
  VPC stays as long as anything newer or tagged runs in it.
- **Deletion protection doesn't keep anything.** Use the tag.
- **Terraform state isn't updated.** After a cleanup, the next plan of a sandbox
  stack offers to create everything again.
- **What it can't delete** it tries again each night, and lists in the app.
- **It never touches** Jumpstart's own roles and stacks, the default VPC, AWS's
  own roles and defaults, or the security services.

The first night on an account counts as day one for everything already in it. If
a region can't be read, nothing in that account is deleted that night, and the
run fails with the reason.

The Sandboxes tab in Jumpstart's app shows each account's owner, spend against
budget, what goes next, and what was deleted in the last 30 days. With
`jumpstart.mode: self-managed`, use the issues and the workflow runs instead.

**Adding it to an existing setup:** apply the aws-org stack, then copy
[`sandbox-cleanup.yml`](../starter/.github/workflows/sandbox-cleanup.yml) into
`.github/workflows/` and replace `JUMPSTART_OWNER`. On GitHub Free, where private
repos have no environments, set `environment: ""`.

## Settings

For everyone, in `infra/jumpstart.yaml`:

```yaml
features:
  sandbox:
    enabled: true
    teams: [engineers, ops, admin]   # who gets an account
    role: developer                  # a key of aws.roles
    budget_usd: 50                   # a month, each
    alert_percents: [50, 80]         # up to 4; 100 is always there
    delete_after_days: 14            # null: never delete anything
    warn_days: 3                     # between the warning and deleting
    keep_max_days: 90                # how far ahead a keep tag may reach
```

For one person, on their `people` line:

```yaml
people:
  - { email: ana@acme.com, ..., teams: [engineers], sandbox: { budget_usd: 200, delete_after_days: 30 } }
  - { email: raj@acme.com, ..., teams: [engineers], sandbox: false }   # no account
  - { email: sam@acme.com, ..., teams: [sales], sandbox: true }        # one, though the team has none
```

`<name>` is the part of the email before the @, with anything but letters and
digits turned into dashes. Set `sandbox: { name: ... }` when:

- two people would share a name
- the account's address, `aws+<prefix>-sandbox-<name>@<domain>`, would pass
  AWS's 64 characters
- someone's email changes and they should keep their account

Don't change a name otherwise. A new name means a new account, and the plan
stops rather than delete the old one.

## Before the first apply: the account limit

AWS allows [10 accounts in an organization by
default](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_reference_limits.html),
fewer in some new ones, and Jumpstart uses 4 or more for itself. Count the people
in `teams`. If the total passes the limit, ask for more in the management account
first ([Service Quotas, AWS
Organizations](https://us-east-1.console.aws.amazon.com/servicequotas/home/services/organizations/quotas),
"Default maximum number of accounts"), or set `enabled: false` until it's
granted. An apply that goes past the limit fails on the extra accounts; run it
again once AWS has raised it.

An apply that adds accounts takes about 5 minutes longer.

## When someone leaves

Set `status: suspended` as usual, and never delete the line. Their access goes on
the next apply, and the cleanup empties the account within about two weeks. Until
then it still bills, and the 100% email goes to the management account's root
address alone.

The account itself stays. To empty it sooner, someone with admin in the
management account can switch to `OrganizationAccountAccessRole` in it. To close
it, use the [Organizations
console](https://us-east-1.console.aws.amazon.com/organizations/v2/home/accounts).
AWS takes 90 days, and the account's email can't be used again, so if the person
comes back to a closed account, give them a new `name`.

`sandbox: false`, leaving `teams`, and `enabled: false` do the same for one
person or everyone. With `delete_after_days: null`, nothing is deleted by itself.

## What a sandbox doesn't have

- **Deploys.** Your pipelines can't deploy to it.
- **Monitoring.** Alerts skip sandboxes, so an experiment pages nobody.
- **Backups.** What the cleanup deletes is gone.
