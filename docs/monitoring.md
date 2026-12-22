# Jumpstart's access to a client

A client chooses how much Jumpstart may reach, in `infra/jumpstart.yaml`.
Everything Jumpstart can do sits on the client's side, where the client can
see it and turn it off: a setting in this file, an IAM role in their AWS, an
app installed in their GitHub org. Jumpstart never holds a write credential
for any client cloud, and never holds any Google or Cloudflare credential.

| Connection | What Jumpstart gets | Off by default | Turn off |
| --- | --- | --- | --- |
| [Jumpstart GitHub App](#the-jumpstart-github-app) | Reads the infra repo, opens PRs, reads workflow runs and the nightly report | Yes: the client installs it | Uninstall the app |
| [AWS monitoring](#aws-monitoring) | Live, read-only view of every account but people's [sandboxes](sandbox.md), with alerts forwarded | Yes | `monitoring.enabled: false` |
| [Nightly report](#nightly-report) | A daily summary of Google and Cloudflare, written by the client's own CI | Written in `managed` mode; read only through the app | `jumpstart.mode: self-managed`, or uninstall the app |
| [Engineer access](#engineer-access) | Time-boxed grants for a Jumpstart engineer, approved by a client admin | Yes | `jumpstart.engineer_access: false` |

Every change Jumpstart proposes is a PR to the client's repo. A client admin
approves it, and the client's own CI applies it with the client's own
credentials. Admins can override any rule and merge any change.

## Modes

```yaml
jumpstart:
  mode: managed            # or self-managed
  engineer_access: false
  engineer_approvers: [admin]
```

- `managed` (the default): the connections above are allowed, each still off
  until the client turns it on.
- `self-managed`: the modules and workflows only. The plan fails if
  `monitoring` or `engineer_access` is turned on, the nightly report writes
  nothing, and Jumpstart engineers in `people` stay suspended. The client
  should not install the Jumpstart GitHub App. Upgrades are the client's
  choice: stay on `?ref=v1` and `@v1` to take each 1.x release, or pin a
  release tag or SHA and bump it by PR.

A self-managed client can check all of this without trusting Jumpstart:

- `jumpstart.mode` in this file, and the config check that enforces it.
- No `aws-*-jumpstart-*-role` in any account (the SCP protects that name
  pattern, so nothing else can create it either).
- No Jumpstart app under the GitHub org's installed apps.
- The modules and the reusable workflows come from public repos, pinned to
  a release tag and a commit SHA, so Jumpstart can't change code that runs
  in the client's CI. A client can mirror both repos into their own org and
  point the pins there.

Switching to `managed` later is this setting plus installing the app.

## The Jumpstart GitHub App

One app, owned by Jumpstart, installed by each managed client on the code
repo that holds `infra/` only. It mints a token per client per request,
which lasts an hour.

- Name: **Jumpstart-sf**, App ID `6254810`, owned by the `jumpstartsf` org.
- A client installs it from https://github.com/apps/jumpstart-sf/installations/new,
  choosing "Only select repositories" and their code repo.
- Its private key lives in Jumpstart's password manager and, as a Pages
  secret, in Jumpstart's monitoring API, which mints the tokens. It never
  goes in a repo.

| Permission | Access | Why |
| --- | --- | --- |
| Metadata | Read | Required by GitHub |
| Contents | Write | Read `jumpstart.yaml`, push the branch for a PR, and start `runner-fallback.yml` ([runners.md](runners.md#when-none-of-your-machines-is-free)) |
| Pull requests | Write | Open PRs: version bumps, people, engineer grants |
| Actions | Read | Read apply runs and download the `jumpstart-report` and `jumpstart-sandbox` artifacts |
| Checks | Read | Show a PR's plan and approval checks |

It has no `workflows` permission, so it can't change `.github/workflows/`,
where the client's credentials are used. Branch protection and the client
admin's review stop it from merging its own PRs. No webhooks are needed.

## AWS monitoring

```yaml
monitoring:
  enabled: true
  jumpstart_account_id: "<from Jumpstart>"
  external_id: <from Jumpstart, unique to this client>
  sink_arn: <from Jumpstart>
  event_bus_arn: <from Jumpstart>
  read_logs: true         # false: metrics, alarms and metadata only
```

With monitoring on, `aws-organization` adds, through one StackSet so later
accounts get it too:

- `aws-org-jumpstart-monitor-role` in every member account but
  [sandboxes](sandbox.md): read-only on metrics, alarms, logs, traces,
  GuardDuty, Security Hub, Config, ECS, load balancers and RDS. It trusts
  only Jumpstart's `aws-security-monitoring-reader-role`, with this client's
  external ID.
- `aws-mgmt-jumpstart-monitor-role` in the management account: cost,
  budgets, org-wide Health and the account list.
- A CloudWatch OAM link sharing metrics, logs and traces into Jumpstart's
  sink, and a rule forwarding alarm changes, GuardDuty findings and Health
  events to Jumpstart's bus.

Every call shows in the client's CloudTrail. `read_logs: false` keeps
Jumpstart out of log lines, which can hold customer data. Turning monitoring
off removes all of it on the next apply. Jumpstart's own side, the sink, bus
and reader role, is `monitoring_hub` in Jumpstart's own `jumpstart.yaml`
(`modules/aws-monitoring-hub`).

### Every region

OAM is regional: a link only reaches a sink in its own region. A client that
runs in more than one region lists Jumpstart's sink for each other region:

```yaml
monitoring:
  sink_arn: <Jumpstart's sink in the primary region>
  sink_arns:
    eu-west-1: <Jumpstart's sink in eu-west-1>
```

The StackSet goes to the primary region first, where the IAM roles are made,
then to every other region in `client.regions.allowed`. Each of those gets the
alert rule (forwarding to Jumpstart's bus across regions) and, where a sink is
listed, the link. A region left out of `sink_arns` still forwards alerts but
shares no metrics. Extra links and instances cost nothing; reads are billed
per query as before.

### Jumpstart's monitoring API

Jumpstart's own `monitoring_hub.console` turns on two things in the hub, for
the monitoring API behind Jumpstart's console and client app
(`jumpstartsf/api`). The setting keeps the name `console` because it names
the hub's role and topic.

- `aws-security-monitoring-console-role`, which trusts the API's own
  OIDC issuer (`console.issuer`, tokens with `sub: console`) and may only
  assume the reader role, and the search role of clients with the SIEM
  (`docs/siem.md`), which the reader role can't. The API never holds an AWS
  key.
- `aws-security-monitoring-console-rule` and `-sns`: every client event on
  the bus, OK states, low findings and SIEM alerts included, pushed over HTTPS to
  `console.ingest_url`. The API checks SNS's signature and the topic ARN,
  and confirms the subscription itself.

```yaml
monitoring_hub:
  console:
    enabled: true
    issuer: https://jumpstart-api.pages.dev/api/public/oidc
    ingest_url: https://jumpstart-api.pages.dev/api/public/ingest/sns
```

Both paths sit under `/api/public`, which the API answers without sign-in
and checks itself (signed tokens, SNS signatures). Use the `pages.dev`
address: Bot Fight Mode on a custom domain challenges AWS's requests.

## Nightly report

The client's `infra-nightly.yml` calls `jumpstart-report.yml` from
reusable-workflows. With the client's own read credentials it writes one
JSON file, kept as the run's `jumpstart-report` artifact for 14 days:

- Google: user counts, active users without 2-Step Verification (admins
  listed apart), users who never signed in or not in 90 days. It reads as
  `identity.terraform_admin` with the `admin.directory.user` scope the
  client already granted.
- Cloudflare, with the nightly drift check's read-only token: each zone's
  SSL mode, minimum TLS, TLS 1.3, Always Use HTTPS, automatic HTTPS
  rewrites, HSTS, DNSSEC, Bot Fight Mode and DNS record counts; each
  tunnel's hostnames; each Pages project's domains and latest deploy; and
  each Access app's domain and session length. A part the token can't read
  is left out and listed under `errors`.

Jumpstart's monitoring API reads the artifact through the GitHub App, and
the console and the client's own view in Jumpstart's app show it. Nothing
leaves the client's repo otherwise.

`sandbox-cleanup.yml` keeps a second artifact, `jumpstart-sandbox`, that the
app's Sandboxes tab reads: per [sandbox account](sandbox.md#cleanup) its
owner, spend, resource names, and what is deleted when.

## Engineer access

Off by default. When an incident needs a Jumpstart engineer inside a
client's systems, they get in through the client's own grants:

1. The client sets `jumpstart.engineer_access: true`, once.
2. Jumpstart opens a PR adding the engineer to `people`, with
   `jumpstart: true` and no teams. A client admin approves and merges it.
   The engineer's Google account is created suspended: it holds nothing.
3. Jumpstart opens a grant PR, one line as in
   [access-requests.md](access-requests.md), for example
   `{ person: eng@jumpstart.example, scope: prod, role: readonly, expires: "2026-12-18", ticket: INC-42 }`.
   Only members of `jumpstart.engineer_approvers` (`admin` by default) can
   approve it, whatever `access_policy` says; the policy's approvals and
   `max_days` still apply. The engineer never counts as an approver.
4. Merge and apply give the access. The engineer is active only while they
   hold an unexpired grant: the first apply after the last one lapses
   suspends their Google account again, and with it every system.

The two PRs are separate because the approval check reads `people` from the
base branch, so a PR can't add the person it grants to.

`engineer_access: false` suspends every Jumpstart engineer on the next
apply, whatever their grants say. The config refuses teams on an engineer:
they get access by grant only. People lines are never deleted (deleting a
Google user deletes their data), so an engineer's line stays, suspended.

Each grant is the engineer's own account, so every session shows in the
client's CloudTrail, Cloudflare audit log and Google admin log under their
name.
