# Modules

The Terraform modules behind Jumpstart. `config` reads your `jumpstart.yaml` and hands every
other module its settings, so you never pass names or IDs around by hand. The
[starter](../starter) wires them together for you.

**In use** modules run a real organization today. **Tested** ones are covered by tests that
simulate the cloud, and haven't run in a real account yet.

**Cost** is what you pay AWS, GitHub, Google or Cloudflare a month, for one of it with the default
settings. "Plus use" means some of it depends on traffic, logs or storage. **Needs first** is what
must exist before you add it; every module also needs `config`. A module's own page has the whole
sum, what raises it, and what a person has to set up. To add up a whole app, see
[golden paths](../docs/golden-paths.md).

<!-- catalog:start -->
<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

## Your settings

| Module | Status | What it's for | Cost a month | Needs first |
| --- | --- | --- | --- | --- |
| [`config`](config/README.md) | In use | Reads `jumpstart.yaml`, fills in [defaults](config/defaults.yaml), checks it for mistakes, and works out every name, group and permission. Also grades your setup for [SOC 2](../docs/soc2.md) | $0 | Nothing |

## People and access

| Module | Status | What it's for | Cost a month | Needs first |
| --- | --- | --- | --- | --- |
| [`gws-identity`](gws-identity/README.md) | In use | Google users, groups and admin roles. Works with Google Workspace and Cloud Identity Free | $0, plus $7 a person on Google Workspace ($0 on Cloud Identity Free) | `aws-bootstrap` |
| [`aws-sso`](aws-sso/README.md) | In use | Who can sign in to which AWS account, and what they can do there | $0 | `aws-organization`, `gws-identity` |
| [`gh-org`](gh-org/README.md) | In use | Your GitHub organization: members, teams, repos, branch and release rules, and deployment environments | $0, plus $4 a person on GitHub Team ($0 on Free) | `aws-organization` |
| [`cf-account`](cf-account/README.md) | In use | Your domain's security settings on Cloudflare, dashboard members, and Google sign-in for internal apps | $0 | `aws-bootstrap` |

## AWS foundation

| Module | Status | What it's for | Cost a month | Needs first |
| --- | --- | --- | --- | --- |
| [`aws-bootstrap`](aws-bootstrap/README.md) | In use | The first step: where Terraform keeps its state, and how CI signs in without stored keys | Under $1 | Nothing |
| [`aws-organization`](aws-organization/README.md) | In use | Your AWS accounts, the guardrails on them, a cost budget, an [alert for root sign-ins](../docs/access-requests.md#the-root-user), and [monitoring access](../docs/monitoring.md). Also a [sandbox account](../docs/sandbox.md) per person (tested) | $0 | `aws-bootstrap` |
| [`aws-log-archive`](aws-log-archive/README.md) | In use | A locked archive of every audit log, and the [SOC 2 evidence locker](../docs/soc2.md#the-evidence-locker) | $1 to $3 | `aws-organization` |
| [`aws-security-services`](aws-security-services/README.md) | Tested | [GuardDuty](../docs/soc2.md#guardduty) threat detection in every account and region | $2 to $10 | `aws-organization` |
| [`aws-siem`](aws-siem/README.md) | Tested | [Security alerts and person search](../docs/siem.md) across AWS, GitHub, Google and Cloudflare | $1 to $5 | `aws-log-archive`, `aws-organization` |
| [`aws-backup`](aws-backup/README.md) | Tested | Daily and monthly backups, copies in another region or account, and monthly restore tests | $1, plus use | `aws-postgres` |
| [`aws-alert-emails`](aws-alert-emails/README.md) | Tested | Turns AWS alerts into [emails you can read](../docs/monitoring.md#alert-emails), with a subject that says what happened. `aws-organization` and `aws-monitoring-hub` use it | $0 | Nothing |
| [`aws-monitoring-hub`](aws-monitoring-hub/README.md) | In use | One place to watch [several AWS organizations](../docs/monitoring.md#the-monitoring-hub) | $1, plus use | `aws-organization` |

## Running your apps

| Module | Status | What it's for | Cost a month | Needs first |
| --- | --- | --- | --- | --- |
| [`env-stack`](env-stack/README.md) | Tested | Builds [one environment](../docs/golden-paths.md#an-environments-stack) from `jumpstart.yaml`: network, load balancer, containers, Postgres, Redis and backups, with the certificate and each service's address. It is what the starter's `infra/envs/<env>` runs | $0, plus the services, databases and caches you list | `aws-organization`, `cf-account` |
| [`env-vpc`](env-vpc/README.md) | Tested | An environment's own [network](../docs/golden-paths.md#an-environments-network), for its load balancer, containers and databases | $0 | `aws-organization` |
| [`aws-ecs-platform`](aws-ecs-platform/README.md) | Tested | An environment's container cluster and its shared HTTPS load balancer | $24 in dev, $27 in prod, plus use | `env-vpc`, `aws-organization`, `cf-account` |
| [`aws-ecs-service`](aws-ecs-service/README.md) | Tested | One service: its image registry, load balancer rule, autoscaling, alarms and deploys, with blue-green or canary if you want them | $6 in dev, $11 in prod, plus use | `aws-ecs-platform`, `env-vpc`, `aws-organization`, `gh-org` |
| [`aws-postgres`](aws-postgres/README.md) | Tested | A private, encrypted Postgres database on RDS or Aurora Serverless | $14 in dev, $15 in prod, plus use | `env-vpc`, `aws-organization` |
| [`aws-redis`](aws-redis/README.md) | Tested | A private, encrypted [Redis](../docs/dev-setup.md#redis) cache or job queue, as Valkey on ElastiCache | $10 in dev, $20 in prod | `env-vpc`, `aws-ecs-platform` |
| [`cf-pages`](cf-pages/README.md) | In use | Static sites on Cloudflare Pages, with previews and optional Google sign-in | $0 | `cf-account`, `gh-org` |
| [`cf-app`](cf-app/README.md) | Tested | [Web apps with an API and a database](../docs/cloudflare-apps.md) on Cloudflare Workers and D1, in every environment, with optional Google sign-in | $0 in dev, $5 in prod | `cf-account`, `gh-org` |
| [`cf-tunnel`](cf-tunnel/README.md) | Tested | [Apps on your own machines](../docs/tunnels.md), published through Cloudflare Tunnels | $0 | `cf-account` |
| [`aws-ci-runners`](aws-ci-runners/README.md) | Tested | [CI jobs on AWS CodeBuild](../docs/runners.md#turning-on-codebuild-hybrid) | By use | `aws-organization`, `gh-org` |

<!-- catalog:end -->

In the starter, [`infra/envs/<env>`](../starter/infra/envs) runs `env-stack`, which uses the five modules
after it and `aws-backup`. [An environment's stack](../docs/golden-paths.md#an-environments-stack) says what it builds.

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
