# SIEM

A SIEM (security information and event management) collects the audit logs of
every system in one place, watches them for things that should never happen,
and lets someone look back at what one person did. Jumpstart's is small on
purpose: it watches the four systems a Jumpstart client runs on (AWS, GitHub,
Google and Cloudflare), knows from `infra/jumpstart.yaml` what is supposed to
be true, and runs in the client's own AWS account for a few dollars a month.

It is a paid add-on, off at every scale. Staff mark it as paid in Jumpstart's
console, and the client turns it on from the app's SIEM page, which opens a
pull request:

```yaml
features:
  security: { siem: true }

siem:                            # these are the defaults
  person_search: true            # look up everything one person did
  searchers: [admin]             # teams whose members may search
  jumpstart_staff_search: false  # true lets Jumpstart's staff search too
  trusted_github_apps: []        # apps, by slug, whose GitHub changes are expected
```

It needs `monitoring` on with an `event_bus_arn`, because its alerts and
person search reach people through Jumpstart's app. Nothing else in the repo
changes: the logs stack's `aws-log-archive` module adds it.

## What it watches for

Changes that come from Terraform, so from a reviewed pull request, never
alert. Critical alerts page; warnings show in the app.

| Rule | Severity | Fires when |
| --- | --- | --- |
| `aws-root-signin` | Critical | Someone signs in as an account's root user, or takes root access to a member account |
| `aws-tampering` | Critical; warning when AWS refused it | Anyone but CI changes CloudTrail, GuardDuty, a service control policy, a log bucket, or the SIEM itself |
| `aws-iam-key` | Critical | Anyone but CI creates an IAM user, its password, or an access key |
| `aws-org-access-role` | Warning | Someone uses `OrganizationAccountAccessRole`, which skips Identity Center |
| `github-owner` | Critical | An organization owner that `jumpstart.yaml` doesn't name |
| `github-repo-public` | Critical | A private repo becomes public |
| `github-ruleset` | Critical when turned off, warning when edited | A branch rule is deleted, disabled or changed outside Terraform |
| `github-app` | Warning | A GitHub App is installed on the organization |
| `github-collaborator` | Warning | Someone outside the organization gets access to a repo |
| `google-super-admin` | Critical | Someone becomes a Google super admin without a grant |
| `google-delegation` | Critical | An app gets domain-wide delegation, so it can act as any user |
| `google-signin` | Warning; critical for a hijacked account or a government-backed attack | Google flags a sign-in as suspicious, or disables an account over one |
| `google-2sv-off` | Warning | Someone's 2-Step Verification is turned off |
| `cloudflare-credential` | Critical | Someone creates a Cloudflare API token, or adds a member by hand |
| `cloudflare-setting` | Warning | Someone changes DNS, Access, TLS or firewall rules in the dashboard |
| `source-quiet` | Warning | A connected system stopped answering for an hour, or CloudTrail for three |

Each alert says who, what, where and what to do next. The same thing seen
again within an hour is one alert. Two readings to know about:

- GitHub has no event for making someone an owner, so the collector compares
  the owners every 5 minutes. For everything else it reads, it waits for a
  second reading, so that a webhook, which says who did it, gets there first.
- Setting up the Google and Cloudflare connections below trips
  `google-delegation` and `cloudflare-credential` when another connection is
  already on. Those are real; acknowledge them.

## Person search

Pick a person and a range of dates, and see what they did in all four systems
in one list, newest first. Everything is kept for a year. On the first day it
holds the last week from Google and Cloudflare; AWS and GitHub start then. Typical uses: someone's
laptop was stolen, someone left on bad terms, or an alert names a person and
you want to see the hour around it.

- **Who may search**: active members of the teams under `siem.searchers`. The
  function in the client's account checks this, not only the app. Jumpstart's
  staff can't, unless `jumpstart_staff_search` is true.
- **Every search is recorded**, in the app for all searchers to see, and in
  the locked archive, where nobody can delete it.
- **People are matched** by work email in AWS (Identity Center names each
  session after it), Google and Cloudflare, and by `people[].github` in
  GitHub. A GitHub login the file doesn't know is `github:<login>`, an IAM
  user `aws:<name>`, and root `aws-root`; those can be searched too.
- **What it leaves out**: what programs do, API tokens included; GitHub
  pushes, pull requests and code (the app can't read them); Cloudflare Access
  sign-ins; email, files and chat; and reading, beyond one line per hour for each kind of AWS read.

### Telling your people

Tell everyone that their work accounts are logged and can be searched, before
turning this on. Some places require it: New York asks for written notice
when someone is hired and a posted one, and the UK's regulator says workers
must be told. A paragraph in the handbook covers most cases; check with a
lawyer for where your people live. Set `person_search: false` to have the
alerts without it: then no rows about people are kept.

## How it works

Everything runs in the log account (`security-audit`, or `security-logs`
where a client split it out).

| Part | What it does |
| --- | --- |
| `aws-security-siem-collect-fn` | Every 5 minutes: reads GitHub's owners, apps, collaborators, repos and rules, Google's admin and sign-in reports, and Cloudflare's audit log. Notices a source that stopped |
| `aws-security-siem-webhook-fn` | GitHub's webhooks, over a public URL. Keeps only what carries GitHub's signature. Can read the webhook secret and nothing else |
| `aws-security-siem-detect-fn` | Runs for each new object in the archive, CloudTrail's files included: applies the rules, sends alerts, fills person search |
| `aws-security-siem-search-fn` | Answers Jumpstart's app: which sources are connected, and person search |
| `aws-security-siem-activity-ddb` | Person search's rows for a year, and the collector's place in each log |
| `aws-security-jumpstart-siem-search-role` | What Jumpstart's app signs in as, with the client's external ID. May call the search function and nothing else. Trusts the app's own role, not the reader role that staff can use |

Raw events go under `siem/` in the archive bucket, with the same Object Lock
and retention as CloudTrail's. The table can be rebuilt from it. Alerts go to
the account's event bus as `jumpstart.siem` events, and from there to
Jumpstart's bus with the alarms and GuardDuty findings (`docs/monitoring.md`).

At the `free` scale there is no org trail, so the AWS rules have nothing to
read; the other three systems work the same.

CloudTrail files arrive about 5 minutes after the event, Cloudflare's and
GitHub's within 5, and Google says sign-in events can take a few hours.

## Connecting the systems

AWS connects by itself. The app's SIEM page walks through the other three
after the first apply. Each is a separate, read-only credential that only the
client's own account holds:

| System | Credential | May read |
| --- | --- | --- |
| GitHub | A GitHub App of the client's own, "<company> SIEM" | Organization administration and members, repository administration and metadata. No code |
| Google | No key: the collector's AWS role signs in through Workload Identity Federation as one service account with domain-wide delegation | `admin.reports.audit.readonly` |
| Cloudflare | An API token | Account settings, which holds the audit log |

The setup scripts (`modules/aws-siem/setup`: `connect.sh` for AWS CloudShell in
the log account, `google-cloud.sh` for Google Cloud Shell) put them in Parameter Store, encrypted, in the log account:
`/jumpstart/siem/github`, `github-webhook`, `google` and `cloudflare`. Not in
Terraform, so they are never in its state. Deleting one disconnects that
system, and says so with `source-quiet`.

To replace the GitHub App's key: generate a new one in the app's settings,
upload the file to CloudShell in the log account, run `connect.sh github` with
`--app-id` and `--key-file` in place of `--code`, then delete the old key.

## Cost

About $1 to $5 a month for a small company: Lambda (inside its free tier),
DynamoDB on demand, and storage in the archive. Enterprise's S3 object events
(`logs.trail_data_events`) make the detector read far more, so expect more
there. `docs/scaling.md` in Jumpstart's repo keeps the numbers.

## Turning it off

Set `features.security.siem: false`. The next apply removes the functions,
the table and the role. What it wrote to the archive stays for the bucket's
retention. Then delete the GitHub App, the Cloudflare token, the Google
delegation and the parameters under `/jumpstart/siem`, which Terraform didn't
make.

## Tests

`modules/aws-siem/test` runs every rule and each function whole, against
stand-ins for AWS, GitHub, Google and Cloudflare, and both setup scripts:

```
node --test "modules/aws-siem/test/*.test.mjs"
```

`modules/aws-siem/tests` checks what each role may do.
