# What Jumpstart can reach

You decide how much Jumpstart can see and do in your systems. Every connection is
a setting in your own `infra/jumpstart.yaml`, a read-only role in your AWS, or an
app in your GitHub organization, so you can see it and turn it off. Jumpstart
never holds a write credential for your clouds, or any Google or Cloudflare
credential.

| Connection | What Jumpstart gets | Until you turn it on | Turn it off |
| --- | --- | --- | --- |
| [Jumpstart-sf](#the-jumpstart-github-apps) | Reads the infra repo, its workflow runs and the nightly report, and moves waiting CI jobs to GitHub's runners | Off: you install it | Uninstall the app |
| [Jumpstart-sf Write](#jumpstart-sf-write-optional) | Opens the pull requests you ask for and the ones that fix vulnerable libraries | Off: you install it | Uninstall the app |
| [AWS monitoring](#aws-monitoring) | A live, read-only view of every account but people's [sandboxes](sandbox.md), and your alerts | Off | `monitoring.enabled: false` |
| [Nightly report](#nightly-report) | A daily summary of your Google and Cloudflare settings, written by your own CI | Written in your repo; Jumpstart reads it only through the app | `jumpstart.mode: self-managed`, or uninstall the app |
| [Engineer access](#engineer-access) | Temporary access for a Jumpstart engineer, approved by one of your admins | Off | `jumpstart.engineer_access: false` |

When Jumpstart proposes a change, it opens a pull request in your repo. Your admin
approves it, and your own CI applies it with your own credentials.

## Modes

```yaml
jumpstart:
  mode: managed            # or self-managed
  engineer_access: false
  engineer_approvers: [admin]
```

- **`managed`** (the default) allows the connections above. Each stays off until
  you turn it on.
- **`self-managed`** is the modules and workflows only. The plan fails if
  `monitoring` or `engineer_access` is on, the nightly report writes nothing, and
  Jumpstart engineers stay suspended. Don't install the GitHub Apps. Your repo names exact releases, and
  [you move them yourself](updates.md#by-yourself).

Self-managed, and want to check for yourself?

- There is no `aws-*-jumpstart-*-role` in any of your accounts. A guardrail stops
  anyone but your CI making one.
- There is no Jumpstart app under your GitHub organization's installed apps.
- The modules and workflows are public. Pin them to a commit, or copy both repos
  into your own organization and use those.

To switch to `managed` later, change the setting and install Jumpstart-sf.

## The Jumpstart GitHub Apps

There are two, so that you can let Jumpstart read without letting it change your code.

### Jumpstart-sf

For every client Jumpstart monitors. It reads, and can't change your code.
[Install Jumpstart-sf](https://github.com/apps/jumpstart-sf/installations/new) and
choose "Only select repositories", then the repo that holds `infra/`, and any repo whose jobs
run on your own machines.

| Permission | Access | Used for |
| --- | --- | --- |
| Metadata | Read | Required by GitHub |
| Contents | Read | Reading `jumpstart.yaml` |
| Pull requests | Read | Showing open pull requests |
| Actions | Read | Showing apply runs and the nightly, sandbox and drift reports |
| Checks | Read | Showing a pull request's plan and approval checks |
| Deployments | Write | Only for [moving waiting jobs to GitHub's runners](runners.md#when-none-of-your-machines-is-free): a deployment record starts your `runner-fallback.yml`. It can't merge or change code, and starts no other workflow of Jumpstart's. If a workflow of your own runs `on: deployment`, have it check `github.event.deployment.task` |
| Self-hosted runners (organization) | Read | Seeing that your machines are off, so that jobs don't wait for them |

Its tokens last an hour.

### Jumpstart-sf Write (optional)

You may not need it: with `jumpstart.open_pull_requests: true`, Jumpstart opens the same pull requests
[through your own GitHub access app](github-access.md#jumpstarts-pull-requests), and gets no token.

It only opens pull requests. Install it if you want one of the features that need them:

- [Managed upkeep](updates.md), which fixes vulnerable libraries and images and moves you to new
  releases of Jumpstart's code.
- Turning [SOC 2 enforcement](soc2.md) or the [SIEM](siem.md) on or off from Jumpstart's app.

Everything else works without it. [Install Jumpstart-sf Write](https://github.com/apps/jumpstart-sf-write/installations/new),
choose "Only select repositories", then the repo that holds `infra/`, and any repo
with a lock file or a Dockerfile.

| Permission | Access | Used for |
| --- | --- | --- |
| Metadata | Read | Required by GitHub |
| Contents | Write | Pushing a branch for a pull request |
| Pull requests | Write | Opening the pull requests you ask for, such as [SOC 2 enforcement](soc2.md) or the [SIEM](siem.md), and the ones that [fix a vulnerable library or image](dev-setup.md), with their labels |
| Workflows | Write | Only for the pull request that moves Jumpstart's workflows to [a new release](updates.md), because GitHub asks for it to change any file in `.github/workflows` |

Branch protection stops it from merging its own pull requests, and its pull requests
can't sign in to AWS from a workflow that isn't Jumpstart's. Jumpstart asks GitHub for a
new token for each change, for that one repo and only the permissions it needs. The app's
key is in AWS KMS, which signs for Jumpstart's API and never gives the key out.

## AWS monitoring

Jumpstart watches your alarms, security findings and AWS outages, and can look at
metrics and logs to find out what went wrong.

```yaml
monitoring:
  enabled: true
  jumpstart_account_id: "<from Jumpstart>"
  external_id: <from Jumpstart, unique to you>
  sink_arn: <from Jumpstart>
  event_bus_arn: <from Jumpstart>
  read_logs: true         # false: metrics, alarms and metadata only
```

It adds, in every account and in ones you create later:

- **A read-only role**, `aws-org-jumpstart-monitor-role`, for metrics, alarms, logs,
  traces, GuardDuty, Security Hub, Config, ECS, load balancers and RDS. Only
  Jumpstart's reader role can use it, and only with your external ID.
- **A read-only role in the management account**, `aws-mgmt-jumpstart-monitor-role`,
  for cost, budgets, AWS Health and the account list.
- **A CloudWatch link** that shares metrics, logs and traces with Jumpstart.
- **An alert rule** that forwards alarm changes, GuardDuty findings and Health
  events. The management account has one too, `aws-mgmt-jumpstart-alerts-rule`, in your
  primary region. Its GuardDuty findings come from the security account.
  Each [root sign-in](access-requests.md#the-root-user) to that account is sent too,
  unless the [SIEM](siem.md) is on, which reports those itself.

Every call shows in your CloudTrail. Logs can hold your customers' data, so set
`read_logs: false` to keep Jumpstart out of them. Turning monitoring off removes
all of this on the next apply.

### Every region

If you run in more than one region, list Jumpstart's sink for each of the others:

```yaml
monitoring:
  sink_arn: <Jumpstart's sink in the primary region>
  sink_arns:
    eu-west-1: <Jumpstart's sink in eu-west-1>
```

A region you leave out still forwards alerts but shares no metrics. Extra regions
cost nothing.

### The monitoring hub

`monitoring_hub` in `jumpstart.yaml`, and the `aws-monitoring-hub` module, build the
other end: one account that receives metrics, alerts and findings from many
organizations. Jumpstart runs it for you. You only need it to monitor several AWS
organizations yourself.

### Alert emails

Root sign-ins to the management account, and everything the hub pages on, come as an email
you can read:

```
Subject: Root sign-in: AWS management account

Someone signed in to AWS as root.

When:      Dec 30, 2026, 10:24 UTC
Account:   AWS management account (123456789012)
From:      203.0.113.10, Firefox on Windows
MFA used:  Yes
```

An alarm's subject names the alarm and the account, so your mailbox keeps each alarm in a
conversation of its own. Links open in the AWS console; sign in to that account first. The
emails are plain text, and AWS adds an unsubscribe line to each.

A small Step Functions workflow writes them
([`aws-alert-emails`](../modules/aws-alert-emails/README.md)). If it can't, it sends what AWS
sent, as it came, with the subject "AWS alert (raw)". The hub calls accounts by the names you
give the module in `account_names`, and by their ID otherwise.

## Nightly report

Every night your own CI writes a short report on Google and Cloudflare, with your
own read-only credentials, and keeps it in your repo's workflow run for 14 days.
Jumpstart's app shows it.

- **Google**: how many users you have, who is without 2-Step Verification, and who
  never signed in or hasn't in 90 days.
- **Cloudflare**: each domain's TLS, HTTPS, HSTS, DNSSEC and bot settings, and your
  tunnels, Pages projects and Access apps. Anything the token can't read is listed
  under `errors`.

The [sandbox cleanup](sandbox.md#cleanup) writes a second report: each sandbox's
owner, spend, resources, and what is deleted when.

The [drift check](drift.md) writes a third: what was changed outside Terraform and
what it doesn't manage, with names and no values.

## Engineer access

Off by default. When an incident needs a Jumpstart engineer in your systems, they
get in the same way your own people do:

1. You set `jumpstart.engineer_access: true`, once.
2. Jumpstart opens a pull request that adds the engineer to `people`, with
   `jumpstart: true` and no teams. You approve and merge it. The account is created
   suspended and can do nothing.
3. Jumpstart opens a second pull request with a [grant](access-requests.md), such as
   `{ person: eng@jumpstart.example, scope: prod, role: readonly, expires: "2026-12-18", ticket: INC-42 }`.
   Only your `jumpstart.engineer_approvers` can approve it, and your
   `access_policy` limits still apply. `readonly` shows settings and metrics; files,
   tables and logs take [`data`](access-requests.md#what-each-aws-role-can-read).
4. Merging gives the access. When the last grant ends, the next apply suspends the
   account again.

Engineers use their own named accounts, so everything they do shows in your
CloudTrail, Cloudflare and Google logs. `engineer_access: false` suspends every
Jumpstart engineer on the next apply, whatever their grants say. Keep their lines in
`people`; don't delete them.
