# SOC 2

Jumpstart checks a client's `infra/jumpstart.yaml` against the floor a SOC 2
Type 2 auditor expects from their infrastructure and from how their
application is hosted and shipped, and can refuse any plan that falls below
it. Only a licensed CPA firm issues a SOC 2 report. This covers what
Jumpstart builds; the client's policies, people, laptops and application
code are listed as theirs to do.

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
| `readiness` | Any, `free` included | Grades every floor setting in the config module's `compliance` output, which the scorecard and the client app read. Changes nothing, warns about nothing, fails nothing. |
| `enforced` | `startup` and above | Every floor setting must hold, or the plan fails and names what to fix. The github stack also fails until the org's live two-factor requirement is on. |
| `off` | Any | Reports nothing. |

Every client starts in `readiness`. Enforcement is a paid add-on: the client
turns it on from the client app, which checks the add-on is paid for and
opens a PR that sets `soc2: enforced`. The config can't check payment (the
client controls this file), so the app is where it's gated. Switch to
`enforced` 4 to 6 weeks before the observation window starts, so anything
that fails does so before the window, not inside it.

## The floor

Security (the Common Criteria) is the only category every SOC 2 report
includes, so the floor covers it. Availability and Confidentiality are
switches of their own, for a report that covers them (below). Processing
Integrity and Privacy are about the client's application, which no
infrastructure setting covers.

| Check | Criteria | Holds when |
| --- | --- | --- |
| `org_trail` | CC4.1, CC7.2 | `features.logs.org_trail` is on (off at `free`) |
| `log_retention` | CC7.2 | `features.logs.retention_days` is 365 or more, so logs cover a 12-month window |
| `guardduty` | CC7.2, CC7.3 | `features.security.guardduty` is on (off at `free`) and the security-audit account exists |
| `findings_routed` | CC7.3, CC7.4 | `monitoring` is on and forwards `guardduty`, so Jumpstart pages on high findings |
| `github_2fa` | CC6.1 | `github.org_settings.two_factor_required`; enforced, the org's live setting too |
| `reviews` | CC8.1 | Default branches need 1 or more approvals, and a new push dismisses them |
| `rules_enforced` | CC8.1 | `github.plan` isn't `free`, or every managed repo is public (Free doesn't enforce rulesets on private repos) |
| `secret_scan` | CC6.1, CC7.1 | `secrets / scan` is in `ci.required_checks` |
| `dependabot` | CC7.1 | Dependabot alerts and security updates are on |
| `tls` | CC6.7 | Cloudflare `ssl: strict`, TLS 1.2 or above, Always Use HTTPS |
| `db_backups` | CC7.5 | `features.database.backup_days` is 7 or more |
| `evidence_locker` | CC4.1 | The evidence locker is on: `compliance.evidence_locker: true`, or `soc2: enforced`, which turns it on |

What Jumpstart doesn't let a client turn off isn't checked, because there is
nothing in the file to get wrong: SSO only, no IAM users or access keys in
protected environments, CI on GitHub OIDC, time-boxed and PR-approved grants,
private databases encrypted with their own KMS key, and the SCPs that stop
anyone disabling CloudTrail or GuardDuty.

Left out on purpose, because no criterion needs them: Security Hub, AWS
Config and its SOC 2 conformance pack, Inspector, WAF, the data perimeter
RCP, flow logs, Object Lock compliance mode and 7-year retention. They stay
with the `growth` and `enterprise` scales.

## Your application

An application on Jumpstart's golden paths (its services, databases and
sites in `jumpstart.yaml`, deployed from repos under `github.repos`) is
hosted the way an auditor expects without any setting. These checks, with
`scope: application`, show that per workload. Built in means the golden path
always does it: it is shown for the client and the auditor, never a gap. A
check appears only when there is a workload for it.

| Check | Criteria | Holds when |
| --- | --- | --- |
| `app_db_encryption` | CC6.1, CC6.7 | Built in: every database is encrypted at rest (its own KMS key in protected environments) and refuses connections without TLS (`rds.force_ssl`) |
| `app_db_private` | CC6.1, CC6.6 | Built in: no public endpoint, reachable only from its own services' security groups, and a master password RDS keeps in Secrets Manager and rotates |
| `app_service_boundary` | CC6.6, CC6.7 | Built in: services accept traffic only from their load balancer, which serves TLS 1.2 or above. In `vpc` network mode tasks have public IPs for egress, but their security group admits only the load balancer |
| `app_image_scan` | CC7.1, CC8.1 | Built in: each service's `<service> ready` check, required on its repo, builds, tests and scans its image, failing on fixable High and Critical vulnerabilities by default (`scan_fail_on` in its deploy workflow) |
| `app_secret_scan` | CC6.1, CC7.1 | Every repo a service or site deploys from has `secrets / scan` in its required checks (`github.repos.<repo>.required_checks`; the ci repo's come from `ci.required_checks`) |

Reviews on app repos are the floor's `reviews` check: the default branch
ruleset applies to every managed repo.

What no hosting setting shows is the application's own code, so these are
under `people`, with `scope: application`:

| Id | Criteria | What |
| --- | --- | --- |
| `app_sign_in` | CC6.1 | How people sign in: MFA for staff admin access, and customers' password or SSO rules |
| `app_access_control` | CC6.1, CC6.3 | Role checks and tenant separation, so each customer sees only their own data |
| `app_audit_log` | CC7.2 | A log of who did what in the application |
| `pentest` | CC4.1, CC7.1 | A penetration test once a year, with its findings fixed |

A database, queue or host the application uses outside `jumpstart.yaml` (a
hosted database, another cloud) isn't covered by any of this: it goes on the
vendor list (`vendors`, CC9.2) with that vendor's own SOC 2 report.

## What needs a person

An auditor also asks for evidence no setting can show. The output lists
these under `people`, and the client app's Compliance tab shows them as
"yours to do", with what the auditor will ask to see:

| Id | Criteria | What |
| --- | --- | --- |
| `policies` | CC1.1, CC2.2, CC5.3 | Written security policies, approved and read by staff |
| `people` | CC1.3, CC1.4, CC2.2 | Background checks, security training, an org chart |
| `risk_assessment` | CC3.1 to CC3.4 | A risk assessment, reviewed at least yearly |
| `access_reviews` | CC6.2, CC6.3 | Access reviewed every quarter, leavers removed promptly. Jumpstart opens the review PR (below); approving it is the sign-off |
| `endpoints` | CC6.8 | Laptops encrypted, screen-locked and up to date |
| `incident_response` | CC7.4, CC7.5 | An incident response plan, tested yearly |
| `continuity` | CC9.1 (and A1.2, A1.3 with Availability on) | A business continuity and disaster recovery plan |
| `vendors` | CC9.2 | A vendor list, with critical vendors' SOC 2 reports reviewed |

Availability and Confidentiality add their own (below).

## Availability and Confidentiality

A client adds a category when its customers ask for it in the report, most
often Availability for a service with an uptime commitment. Each one adds
its checks to the floor, graded or enforced like the rest, and its controls
to what needs a person. A check passes when there is nothing in a protected
environment for it to check.

```yaml
compliance:
  availability: true
  confidentiality: true
```

**Availability** (A1):

| Check | Criteria | Holds when | Cost |
| --- | --- | --- | --- |
| `capacity_alarms` | A1.1, A1.2 | `features.service.alarms` is on and `monitoring.forward` has `alarms` and `health`, so Jumpstart pages on errors, unhealthy tasks and AWS outages | None |
| `service_redundancy` | A1.2 | Every service in a protected environment runs 2 or more tasks (`features.service.min_tasks`, or the service's `scale.min`), which ECS spreads across zones | A second task per service |
| `db_standby` | A1.2 | Every protected database has `multi_az` (`features.database.multi_az`) | Doubles the instance price |
| `backup_copies` | A1.2 | `features.backup.plan`, with `copy_region` (a second allowed region) or `copy_to_backup_account` | Backup storage, and the copy's |
| `restore_tests` | A1.3 | `features.backup.restore_testing`: each protected database is restored monthly and checked | A short-lived restored instance each month |

| Id | Criteria | What |
| --- | --- | --- |
| `availability_commitments` | A1.1 | The uptime commitment to customers, recovery time and point objectives, and a capacity review against them |

The `growth` scale has `service_redundancy` and `db_standby` already, and
`enterprise` has all five but `capacity_alarms`, which needs monitoring.

**Confidentiality** (C1): databases encrypted at rest and private,
SSO-only access, and public access blocked on every bucket Jumpstart makes
are always on, so C1.1 has nothing in the file to get wrong. What's left is
disposal:

| Check | Criteria | Holds when |
| --- | --- | --- |
| `retention_bounded` | C1.2 | No service in a protected environment keeps its logs forever (`log_retention_days: 0`). Everything else Jumpstart stores already expires: the log archive, backups, the evidence locker |

| Id | Criteria | What |
| --- | --- | --- |
| `data_inventory` | C1.1 | Confidential data classified, with a list of the systems that hold it |
| `confidentiality_agreements` | C1.1 | Staff and vendors bound by confidentiality agreements |
| `disposal` | C1.2 | Confidential data deleted when its retention ends, including when a customer leaves |

Left out on purpose: the data perimeter RCP, CloudTrail data events and
Macie. None is needed for C1, and they stay with the `enterprise` scale.

## The output

The `compliance` output, for each check: `id`, `title`, `criteria`,
`category` (`security`, `availability` or `confidentiality`), `scope`
(`infrastructure` or `application`), `built_in` (always holds on the golden
path), `pass` and `fix` (what to change). Each of `people` has a `scope` too:
`organization` or `application`. It also carries `mode`, `categories` (those graded),
`gaps` (the ids that fail), `people` (above, each with its `category`),
`can_enforce` (the scale isn't `free`), `ready` (it could be enforced
today), `evidence` (where the evidence locker is, or null) and
`access_review` (its reviewer teams and folder).

The nightly report (reusable-workflows' `jumpstart-report`) grades the config
the same way and keeps the result, which is where the client app reads it.
It sets the config module's `grade_only`, so an enforced config with gaps is
reported rather than stopping the report. Stacks never set it.

## The evidence locker

A Type 2 auditor doesn't test today's settings once. They pick dates across
the observation window (3 to 12 months) and ask what was true on each. The
evidence locker answers that: one JSON snapshot a night, kept where nobody
can change or delete it.

It turns on with `soc2: enforced`, or earlier with `evidence_locker: true`
(any scale, `free` included), so the record already covers the weeks before
the window starts. Turning it on adds, through the logs stack (module
`aws-log-archive`), in the log account (security-audit, or security-logs
when split out):

| What | Name | Why |
| --- | --- | --- |
| Bucket | `aws-security-evidence-logs-<account id>-s3` | Object Lock on every object for `evidence_days` (default 400: a 12-month window plus the audit), in `features.logs.lock_mode`, then deleted. Versioned, SSE-S3, no public access. The name matches the log archive's, so the baseline SCP stops anyone deleting a snapshot or shortening its lock, and anyone but CI changing the bucket |
| Role | `aws-security-evidence-role` | Trusts GitHub OIDC from the ci repo's main branch (and its `infra` environment on GitHub Team). It may add objects under `snapshots/` and nothing else: no reading, deleting or unlocking |
| Reader role | `aws-security-evidence-reader-role` | Trusts the same main branch. It may list snapshots and read them and their locks, for the auditor export, and nothing else |
| Bucket policy | | Denies writes from anyone but that role, so the record holds only what the nightly job wrote |
| Variable | `AWS_EVIDENCE_ACCOUNT_ID` on the ci repo | Set by the github stack, so the nightly job knows where to write |

Each night the `evidence` job of the nightly workflow (reusable-workflows'
`jumpstart-evidence`) writes `snapshots/<yyyy>/<mm>/<dd>/<repo>-<run id>-<attempt>.json`
with:

- **access** (CC6.2, CC6.3): everyone in `people` with their teams, and
  every grant in force with the pull request that added it, its author and
  who approved it.
- **changes** (CC8.1): each pull request merged into the default branch the
  day before (UTC), with its author, approving reviews and the result of
  every check on the merged commit, and each release tag made that day.
- **soc2** (CC4.1): the grades in the config module's `compliance` output,
  as of that night's commit.
- **report**: that night's Jumpstart report (Google users' 2-Step
  Verification and suspension, Cloudflare zone settings), when the report
  job ran.

The bucket and role cost nothing to speak of: a few KB a night is well under
a cent a month.

### Exporting for the auditor

When the auditor sends their sample dates, or asks for the whole window,
run **Export SOC 2 evidence** (`infra-evidence-export.yml`) from the Actions
tab with the first and last day. It calls reusable-workflows'
`jumpstart-evidence-export`, which signs in to the reader role, downloads
every snapshot in that range with the date each one stays locked until, and
leaves one artifact, `evidence-<from>-<to>`, for 7 days:

- `index.csv`: one row per piece of evidence, by Trust Services Criteria ID
  (`criteria`, `date`, `kind`, `item`, `detail`, and the snapshot it is in).
  Filter on `CC8.1` for every merged change, `CC6.2` for who had access, and
  so on.
- `pull_requests.csv`: every pull request merged in the range, once, with
  who merged it, who approved it and how many checks passed.
- `snapshots/`: the snapshots themselves, unchanged, for the auditor to
  check against the index.

Hand the auditor the artifact. The snapshots are the evidence; the CSVs only
make them quick to sample.

## Access reviews

CC6.2 and CC6.3 want access reviewed on a schedule and leavers removed
promptly. Jumpstart knows who has what, so each quarter
`infra-access-review.yml` (reusable-workflows' `access-review`) opens a pull
request that adds `infra/access-reviews/<yyyy>-q<n>.md`:

- everyone in `people`, with their teams, AWS groups, GitHub org role, teams
  and repo grants, Cloudflare roles, Google admin roles and grants in force;
- what changed since the last review: people added, removed or suspended,
  and access added or removed (it diffs against the last review's `.json`
  copy, written beside each `.md`).

The teams in `compliance.access_reviewers` (default `admin`) are asked to
review. Approving and merging the PR is the sign-off, and the evidence
locker records it with the night's merged PRs. Access that should go is
removed in its own PR to `jumpstart.yaml` first, as any change. Nobody
should sign off on their own access alone: a one-person admin team says so
in the PR, which records it as an exception, until a second reviewer from
another team can approve.

The PR is opened with the access agent's GitHub App
(`ACCESS_AGENT_CLIENT_ID`, `ACCESS_AGENT_APP_KEY`, the one
`infra-access-cleanup.yml` uses), so the repo's checks run on it.

## GuardDuty

The `foundation/security` stack (module `aws-security-services`) turns
GuardDuty on in every account and every allowed region, run from
security-audit as its delegated administrator:

1. A detector in security-audit and in the management account, per region.
2. The management account names security-audit GuardDuty's delegated
   administrator, in each region.
3. security-audit turns GuardDuty on for every account in the org, existing
   and future (auto-enable `ALL`; AWS takes up to 24 hours to reach every
   account), and adds the management account as a member, which auto-enable
   leaves out.

GuardDuty's protection plans (S3, EKS, malware scans, RDS logins, Lambda
network activity, runtime monitoring) are billed on their own, and AWS turns
most of them on by default. Jumpstart sets every one explicitly, off unless
`features.security.guardduty_protections` names it:

```yaml
features:
  security:
    guardduty_protections: [s3, rds]   # any of s3, eks, malware, rds, lambda, runtime
```

With none, GuardDuty reads CloudTrail management events, VPC flow logs and
DNS logs: about $4 per million management events and $1 per GB of logs, a
few dollars a month for a small org, after a 30-day free trial per account
and region ([pricing](https://aws.amazon.com/guardduty/pricing)).

Turning `features.security.guardduty` off removes the delegation and both
detectors on the next apply. Member accounts keep GuardDuty on until it is
turned off in each of them.
