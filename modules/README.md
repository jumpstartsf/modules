# Modules

The Terraform modules behind Jumpstart. `config` reads your `jumpstart.yaml` and hands every
other module its settings, so you never pass names or IDs around by hand. The
[starter](../starter) wires them together for you.

**In use** modules run a real organization today. **Tested** ones are covered by tests that
simulate the cloud, and haven't run in a real account yet.

## Your settings

| Module | Status | What it's for |
| --- | --- | --- |
| `config` | In use | Reads `jumpstart.yaml`, fills in [defaults](config/defaults.yaml), checks it for mistakes, and works out every name, group and permission. Also grades your setup for [SOC 2](../docs/soc2.md) |

## People and access

| Module | Status | What it's for |
| --- | --- | --- |
| `gws-identity` | In use | Google users, groups and admin roles. Works with Google Workspace and Cloud Identity Free |
| `aws-sso` | In use | Who can sign in to which AWS account, and what they can do there |
| `gh-org` | In use | Your GitHub organization: members, teams, repos, branch and release rules, and deployment environments |
| `cf-account` | In use | Your domain's security settings on Cloudflare, dashboard members, and Google sign-in for internal apps |

## AWS foundation

| Module | Status | What it's for |
| --- | --- | --- |
| `aws-bootstrap` | In use | The first step: where Terraform keeps its state, and how CI signs in without stored keys |
| `aws-organization` | In use | Your AWS accounts, the guardrails on them, a cost budget, and [monitoring access](../docs/monitoring.md). Also a [sandbox account](../docs/sandbox.md) per person (tested) |
| `aws-log-archive` | In use | A locked archive of every audit log, and the [SOC 2 evidence locker](../docs/soc2.md#the-evidence-locker) |
| `aws-security-services` | Tested | [GuardDuty](../docs/soc2.md#guardduty) threat detection in every account and region |
| `aws-siem` | Tested | [Security alerts and person search](../docs/siem.md) across AWS, GitHub, Google and Cloudflare |
| `aws-backup` | Tested | Daily and monthly backups, copies in another region or account, and monthly restore tests |
| `aws-monitoring-hub` | In use | One place to watch [several AWS organizations](../docs/monitoring.md#the-monitoring-hub) |

## Running your apps

| Module | Status | What it's for |
| --- | --- | --- |
| `aws-ecs-platform` | Tested | An environment's container cluster and its shared HTTPS load balancer |
| `aws-ecs-service` | Tested | One service: its image registry, load balancer rule, autoscaling, alarms and deploys, with blue-green or canary if you want them |
| `aws-postgres` | Tested | A private, encrypted Postgres database on RDS or Aurora Serverless |
| `aws-redis` | Tested | A private, encrypted [Redis](../docs/dev-setup.md#redis) cache or job queue, as Valkey on ElastiCache |
| `cf-pages` | In use | Static sites on Cloudflare Pages, with previews and optional Google sign-in |
| `cf-tunnel` | Tested | [Apps on your own machines](../docs/tunnels.md), published through Cloudflare Tunnels |
| `aws-ci-runners` | Tested | [CI jobs on AWS CodeBuild](../docs/runners.md#turning-on-codebuild-hybrid) |

A network module for each environment (`env-vpc`) is planned. The modules that run containers and
databases need it, or a network of your own.

Sign-in for your app's own customers is a package, not a module: [packages/auth](../packages/auth/README.md).

## Using one

```hcl
module "config" {
  source      = "git::https://github.com/jumpstartsf/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}
```

Each stack in [`starter/infra/foundation`](../starter/infra/foundation) shows how to pass its settings
to a module. No module configures a provider for you. A module's `variables.tf` and `outputs.tf`
describe what goes in and comes out.
