# Sandbox accounts

Every scale but free gives each person who builds things an AWS account of
their own to try things in, with a monthly budget that emails them and a
nightly cleanup that deletes what is two weeks old. It is
called `<prefix>-sandbox-<name>`, sits in the `Sandbox` OU, and only its owner
can sign in to it. Nothing in it can join the dev or prod network.

They find it in the AWS access portal next to dev, with the permission set
`aws-sandbox-developer-ps`: the same rights as engineers have in dev
(PowerUserAccess, plus IAM roles under `/app/` that carry the workload
boundary). The guardrails for every account apply, allowed regions included.

## Budgets

| When | Who gets an email |
| --- | --- |
| Spend passes 50% and 80% of the budget (`alert_percents`) | The owner |
| Spend passes 100% | The owner and the management account's root address |

- **Nothing stops spending.** A budget only sends emails; someone has to
  delete what is running, or the [cleanup](#cleanup) does when it is old.
- **Emails come late.** AWS refreshes billing data [at least once a
  day](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html),
  so a large mistake can run for a day before anyone hears of it.
- Credits and refunds don't count, so a budget works for a client living on
  AWS credits too.
- Budgets without actions are
  [free](https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/),
  and so are the accounts. The client pays for what runs in them, and a
  little for the scale's security services, which cover every account.

## Cleanup

Every night `sandbox-cleanup.yml` in the infra repo looks at each account.
Everything in it, in every allowed region, is deleted 14 days after it first
appeared.

- **A warning comes first.** Three days ahead, a GitHub issue in the infra
  repo, assigned to the owner, lists what goes and when. It is updated each
  night and closes by itself. Without a posted warning nothing is deleted.
- **To keep something**, tag it `jumpstart:keep-until` with a date, such as
  `2027-01-31`, at most 90 days ahead. Tag what it needs too, such as its role
  or bucket. When the date nears, the warning comes again; move the date to
  keep it longer.
- **Some things go together.** A CloudFormation stack is deleted as a stack,
  14 days after its newest part appeared, and a tag on the stack or any part
  keeps all of it. A VPC and its subnets, gateways and security groups stay as
  long as anything newer or tagged runs in the VPC.
- **Terraform state isn't updated.** After a cleanup, the next plan of a
  sandbox stack offers to create everything again.
- **Deletion protection doesn't help.** The cleanup turns it off; the tag is
  how to keep something.
- **What it can't delete** it tries again each night, and lists in the app.
- **What it never touches:** Jumpstart's own roles, policies and stacks, the
  default VPC, AWS's service roles and defaults, and the security services.

The first night on an account counts as day one for everything already in it.
If a region can't be read, nothing in that account goes that night, and the
workflow run fails with the reason.

**In Jumpstart's app**, the Sandboxes tab shows each account's owner, spend
against budget, what goes next, what was deleted in the last 30 days and what
couldn't be. It reads the workflow's `jumpstart-sandbox` artifact, which is
not written with `jumpstart.mode: self-managed`; there, the issues and the
workflow runs say the same.

**Clients from before the cleanup:** apply the aws-org stack, then copy
[`sandbox-cleanup.yml`](../starter/.github/workflows/sandbox-cleanup.yml) from
the starter into `.github/workflows/` and replace `JUMPSTART_OWNER`. Without
that file nothing is ever deleted. On GitHub Free, where private repos have
no environments, set `environment: ""`.

## Settings

For everyone, in `infra/jumpstart.yaml`:

```yaml
features:
  sandbox:
    enabled: true                    # off in free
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
digits turned into dashes. Set `sandbox: { name: ... }` when two people would
share a name, when the root address (`aws+<prefix>-sandbox-<name>@<domain>`)
would pass AWS's 64 characters, or to keep the account of someone whose email
changes. Otherwise never change it: a new name means a new account, and the
plan stops because Terraform won't delete the old one.

## Before the first apply: the account limit

AWS allows [10 accounts in an organization by
default](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_reference_limits.html),
fewer in some new ones, and Jumpstart's own take 4 or more. Count the people
in `teams`. If the total passes the limit, ask for more in the management
account first ([Service Quotas, AWS
Organizations](https://us-east-1.console.aws.amazon.com/servicequotas/home/services/organizations/quotas),
"Default maximum number of accounts"), or set `enabled: false` until it is
granted. Past the limit the aws-org apply fails on the extra accounts; run it
again once AWS has raised it.

An apply that adds accounts takes 5 minutes longer: the workload boundary has
to reach them before aws-sso can assign them.

## When someone leaves

Set `status: suspended` as usual, and never delete the line. Their access goes on the next apply. The
account stays, because AWS takes 90 days to close one and never lets its email
be used again. The cleanup goes on, so what they left is gone within about two
weeks; its issues then mention nobody. Until then it still bills, and the 100%
email goes to the management account's root address alone. With
`delete_after_days: null` nothing goes by itself. Someone with admin in the
management account can switch to `OrganizationAccountAccessRole` in the
account to empty it, or
[close it](https://us-east-1.console.aws.amazon.com/organizations/v2/home/accounts).
If they come back to a closed account, give them a new `name`.

`sandbox: false`, leaving `teams`, and `enabled: false` do the same for
one person or everyone.

## What isn't there

- **Deploys.** Pipelines can't deploy to a sandbox: the only role CI has there
  is the cleanup's, from `main`. It is for trying things by hand; what works
  goes to dev through a pull request.
- **Jumpstart's monitoring.** The read role, the CloudWatch link and the alerts
  skip the Sandbox OU, so an experiment pages nobody.
- **Backups.** Nothing is backed up, and what the cleanup deletes is gone.
