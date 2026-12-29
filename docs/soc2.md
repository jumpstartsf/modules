# SOC 2

Get your infrastructure ready for a SOC 2 Type 2 audit, and keep proof of it.
Jumpstart grades your `infra/jumpstart.yaml` against what an auditor expects from
your cloud, code and hosting, tells you what to fix, collects evidence every night,
and opens a quarterly access review.

It covers what Jumpstart builds. Your policies, people, laptops and application code
are yours to do, and [listed below](#what-needs-a-person). The report itself comes from
a licensed CPA firm.

```yaml
compliance:
  soc2: readiness          # readiness (the default) | enforced | off
  evidence_locker: null    # null: on once enforced. true: on now (see "The evidence locker")
  evidence_days: 400       # how long each night's snapshot is kept, locked; 365 or more
  access_reviewers: [admin]  # teams that sign off the quarterly access review
  availability: false      # true adds the Availability checks (see "Availability and Confidentiality")
  confidentiality: false   # true adds the Confidentiality checks
```

| Mode | Scale | What it does |
| --- | --- | --- |
| `readiness` | Any | Grades every setting and shows the result in Jumpstart's app. Changes nothing and fails nothing |
| `enforced` | `startup` and above | Every check must pass, or the plan fails and names what to fix |
| `off` | Any | Reports nothing |

Start with `readiness`, close the gaps, then turn on `enforced`, an add-on, from
Jumpstart's app. Do it 4 to 6 weeks before your observation window starts, so anything
that fails does so before the window.

## The floor

These checks cover Security, the one category every SOC 2 report includes.
Availability and Confidentiality are [optional](#availability-and-confidentiality).

| Check | Criteria | Passes when |
| --- | --- | --- |
| `org_trail` | CC4.1, CC7.2 | `features.logs.org_trail` is on (off at `free`) |
| `log_retention` | CC7.2 | `features.logs.retention_days` is 365 or more |
| `guardduty` | CC7.2, CC7.3 | `features.security.guardduty` is on (off at `free`) and the security-audit account exists |
| `findings_routed` | CC7.3, CC7.4 | `monitoring` is on and forwards `guardduty`, so Jumpstart pages on high findings |
| `github_2fa` | CC6.1 | `github.org_settings.two_factor_required` is on; when enforced, on GitHub too |
| `reviews` | CC8.1 | Default branches need 1 or more approvals, and a new push dismisses them |
| `rules_enforced` | CC8.1 | `github.plan` isn't `free`, or every managed repo is public |
| `secret_scan` | CC6.1, CC7.1 | `secrets / scan` is in `ci.required_checks` |
| `dependabot` | CC7.1 | Dependabot alerts and security updates are on |
| `tls` | CC6.7 | Cloudflare `ssl: strict`, TLS 1.2 or above, Always Use HTTPS |
| `db_backups` | CC7.5 | `features.database.backup_days` is 7 or more |
| `evidence_locker` | CC4.1 | [The evidence locker](#the-evidence-locker) is on |

Some things are always on, so there is nothing to check: single sign-on, no IAM users or
access keys in protected environments, CI without stored AWS keys, temporary access
approved in a pull request, private and encrypted databases, and guardrails that stop
anyone turning off CloudTrail or GuardDuty.

SOC 2 doesn't require Security Hub, AWS Config, Inspector, a WAF, flow logs or 7-year
log retention, so they aren't checked.

## Your application

Services, databases and sites you run through `jumpstart.yaml` are hosted the way an
auditor expects. These checks show that for each one, and appear once you have a
workload they apply to. "Built in" means it's always true.

| Check | Criteria | Passes when |
| --- | --- | --- |
| `app_db_encryption` | CC6.1, CC6.7 | Built in: every database is encrypted at rest and refuses connections without TLS |
| `app_db_private` | CC6.1, CC6.6 | Built in: databases have no public endpoint, only their own services can reach them, and AWS keeps and rotates the password |
| `app_service_boundary` | CC6.6, CC6.7 | Built in: services accept traffic only from their load balancer, over TLS 1.2 or above |
| `app_image_scan` | CC7.1, CC8.1 | Built in: every service is built, tested and scanned before it merges, and fails on High and Critical vulnerabilities that have a fix (`scan_fail_on` in its deploy workflow) |
| `app_secret_scan` | CC6.1, CC7.1 | Every repo a service or site deploys from has `secrets / scan` in its required checks (`github.repos.<repo>.required_checks`; the ci repo's come from `ci.required_checks`) |

The application's own code is yours:

| Id | Criteria | What |
| --- | --- | --- |
| `app_sign_in` | CC6.1 | How people sign in: MFA for staff admin access, and customers' password or SSO rules |
| `app_access_control` | CC6.1, CC6.3 | Role checks and tenant separation, so each customer sees only their own data |
| `app_audit_log` | CC7.2 | A log of who did what in the application |
| `pentest` | CC4.1, CC7.1 | A penetration test once a year, with its findings fixed |

A database, queue or host outside `jumpstart.yaml` isn't covered here. Put it on your
vendor list, with that vendor's own SOC 2 report.

## What needs a person

An auditor also asks for things no setting can show. The app's SOC 2 page lists them
as "yours to do":

| Id | Criteria | What |
| --- | --- | --- |
| `policies` | CC1.1, CC2.2, CC5.3 | Written security policies, approved and read by staff |
| `people` | CC1.3, CC1.4, CC2.2 | Background checks, security training, an org chart |
| `risk_assessment` | CC3.1 to CC3.4 | A risk assessment, reviewed at least yearly |
| `access_reviews` | CC6.2, CC6.3 | Access reviewed every quarter, leavers removed promptly. Jumpstart [opens the review](#access-reviews); approving it is the sign-off |
| `endpoints` | CC6.8 | Laptops encrypted, screen-locked and up to date |
| `incident_response` | CC7.4, CC7.5 | An incident response plan, tested yearly |
| `continuity` | CC9.1 (and A1.2, A1.3 with Availability on) | A business continuity and disaster recovery plan |
| `vendors` | CC9.2 | A vendor list, with critical vendors' SOC 2 reports reviewed |

## Availability and Confidentiality

Add a category when your customers ask for it in the report, most often Availability for
a service with an uptime commitment. Each adds checks to the floor, and items to what
needs a person.

```yaml
compliance:
  availability: true
  confidentiality: true
```

**Availability** (A1), for protected environments:

| Check | Criteria | Passes when | AWS cost |
| --- | --- | --- | --- |
| `capacity_alarms` | A1.1, A1.2 | `features.service.alarms` is on and `monitoring.forward` has `alarms` and `health` | None |
| `service_redundancy` | A1.2 | Every service runs 2 or more tasks (`features.service.min_tasks`, or the service's `scale.min`) | A second task per service |
| `db_standby` | A1.2 | Every database has `multi_az` (`features.database.multi_az`) | Doubles the instance price |
| `backup_copies` | A1.2 | `features.backup.plan` is on, with `copy_region` (a second allowed region) or `copy_to_backup_account` | Backup storage, and the copy's |
| `restore_tests` | A1.3 | `features.backup.restore_testing` is on: each database is restored monthly and checked | A short-lived restored instance each month |

| Id | Criteria | What |
| --- | --- | --- |
| `availability_commitments` | A1.1 | The uptime commitment to customers, recovery time and point objectives, and a capacity review against them |

The `growth` scale already has `service_redundancy` and `db_standby`, and `enterprise` has
all but `capacity_alarms`.

**Confidentiality** (C1). Encryption, private databases, single sign-on and blocked public
access on storage are always on, so what's left is deleting data on time:

| Check | Criteria | Passes when |
| --- | --- | --- |
| `retention_bounded` | C1.2 | No service in a protected environment keeps its logs forever (`log_retention_days: 0`) |

| Id | Criteria | What |
| --- | --- | --- |
| `data_inventory` | C1.1 | Confidential data classified, with a list of the systems that hold it |
| `confidentiality_agreements` | C1.1 | Staff and vendors bound by confidentiality agreements |
| `disposal` | C1.2 | Confidential data deleted when its retention ends, including when a customer leaves |

## The evidence locker

An auditor picks dates across your observation window, usually 3 to 12 months, and asks
what was true on each. The evidence locker answers that: one snapshot a night, kept in
your own AWS account where nobody can change or delete it.

It turns on with `soc2: enforced`, or earlier with `evidence_locker: true` at any scale, so
your record can start before the window does. Each snapshot holds:

- **access** (CC6.2, CC6.3): everyone in `people` with their teams, and every grant in
  force, with the pull request that added it and who approved it
- **changes** (CC8.1): every pull request merged the day before (UTC), with its author,
  reviews and checks, and every release
- **soc2** (CC4.1): that night's grades
- **report**: the night's [Google and Cloudflare report](monitoring.md#nightly-report)

Snapshots are locked for `evidence_days` and then deleted. The nightly job can only add
them, and a separate role can only read them. Storage costs well under a cent a month.

### Exporting for the auditor

When the auditor sends sample dates, or asks for the whole window, run **Export SOC 2
evidence** (`infra-evidence-export.yml`) from the Actions tab with the first and last day.
It leaves one download, `evidence-<from>-<to>`, for 7 days:

- `index.csv`: one row per piece of evidence, by criteria. Filter on `CC8.1` for every
  merged change, `CC6.2` for who had access, and so on.
- `pull_requests.csv`: every pull request merged in the range, with who merged it, who
  approved it and how many checks passed.
- `snapshots/`: the snapshots themselves, unchanged, to check the lists against.

Hand the auditor the whole download.

## Access reviews

Each quarter, `infra-access-review.yml` opens a pull request that lists:

- everyone in `people`, with what they can reach in AWS, GitHub, Cloudflare and Google
- what changed since the last review: people added, removed or suspended, and access added
  or removed

The teams in `compliance.access_reviewers` (default `admin`) are asked to review. Approving
and merging it is the sign-off, and the evidence locker keeps the record. If someone's
access should go, remove it from `jumpstart.yaml` in its own pull request first.

Nobody should sign off on their own access alone. If your admin team is one person, say so
in the pull request, which records the exception.

It uses the same GitHub App as `infra-access-cleanup.yml` (`ACCESS_AGENT_CLIENT_ID` and
`ACCESS_AGENT_APP_KEY`, in the `access` environment).

## GuardDuty

GuardDuty is AWS's threat detection. `features.security.guardduty` turns it on in every
account and every region you allow, including accounts you add later, and runs it from the
security-audit account. AWS takes up to 24 hours to reach every account.

It reads CloudTrail management events, VPC flow logs and DNS logs: about $4 per million
management events and $1 per GB of logs, a few dollars a month for a small company, after a
30-day free trial ([pricing](https://aws.amazon.com/guardduty/pricing)).

Its extra protection plans are billed separately and stay off unless you name them:

```yaml
features:
  security:
    guardduty_protections: [s3, rds]   # any of s3, eks, malware, rds, lambda, runtime
```

If you turn `features.security.guardduty` off later, also turn it off in each member account,
where it stays on.

## Reading the grades yourself

The config module's `compliance` output holds the same grades the app shows: for each check,
its `id`, `title`, `criteria`, `category`, `scope`, `built_in`, `pass` and `fix` (what to
change), plus `gaps` (what fails), `people` (what needs a person), `ready` (whether
you could enforce today), `evidence` and `access_review`.
