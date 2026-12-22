# Sandbox accounts

Every scale but free gives each person who builds things an AWS account of
their own to try things in, with a monthly budget that emails them. It is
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
  delete what is running.
- **Emails come late.** AWS refreshes billing data [at least once a
  day](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html),
  so a large mistake can run for a day before anyone hears of it.
- Credits and refunds don't count, so a budget works for a client living on
  AWS credits too.
- Budgets without actions are
  [free](https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/),
  and so are the accounts. The client pays for what runs in them, and a
  little for the scale's security services, which cover every account.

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
```

For one person, on their `people` line:

```yaml
people:
  - { email: ana@acme.com, ..., teams: [engineers], sandbox: { budget_usd: 200 } }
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
be used again. What they left running still bills, and the 100% email goes to
the management account's root address alone. Someone with admin in the
management account can switch to `OrganizationAccountAccessRole` in the
account to empty it, or
[close it](https://us-east-1.console.aws.amazon.com/organizations/v2/home/accounts).
If they come back to a closed account, give them a new `name`.

`sandbox: false`, leaving `teams`, and `enabled: false` do the same for
one person or everyone.

## What isn't there

- **CI.** Pipelines have no role in a sandbox. It is for trying things by hand;
  what works goes to dev through a pull request.
- **Jumpstart's monitoring.** The read role, the CloudWatch link and the alerts
  skip the Sandbox OU, so an experiment pages nobody.
- **Backups and cleanup.** Nothing is backed up, and nothing is deleted for
  you.
