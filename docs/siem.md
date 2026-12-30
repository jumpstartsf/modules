# SIEM

Get an alert when something happens that never should, and look back at what one
person did. A SIEM (security information and event management) collects audit logs
in one place and watches them. This one covers the four systems a startup on
Jumpstart runs on, AWS, GitHub, Google and Cloudflare, and compares them with what
`infra/jumpstart.yaml` says should be true. It runs in your own AWS account, for a
few dollars a month in AWS costs.

Use it to:

- hear about a root sign-in, a repo made public or a new super admin within
  minutes
- see what an account did after a laptop is stolen or someone leaves
- show an auditor that someone is watching

It's an optional add-on, off by default. Turn it on from the SIEM page in
Jumpstart's app, which opens a pull request:

```yaml
features:
  security: { siem: true }

siem:                            # these are the defaults
  person_search: true            # look up everything one person did
  searchers: [admin]             # teams whose members may search
  jumpstart_staff_search: false  # true lets Jumpstart's staff search too
  trusted_github_apps: []        # apps, by slug, whose GitHub changes are expected
```

It needs [monitoring](monitoring.md#aws-monitoring) on, because alerts and search
reach you through Jumpstart's app.

## What it watches for

Changes made by Terraform came from a reviewed pull request, so they never alert.
Critical alerts page someone; warnings show in the app.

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

Each alert says who, what, where and what to do next. The same thing seen again
within an hour is one alert.

Without the SIEM you still get an email for a
[root sign-in to the management account](access-requests.md#the-root-user).

Most events arrive within about 5 minutes. Google's sign-in events can take a few
hours.

Connecting Google or Cloudflare (below) can itself trip `google-delegation` or
`cloudflare-credential`. Those alerts are real; acknowledge them.

## Person search

Pick a person and a range of dates, and see what they did in all four systems in
one list, newest first. Events are kept for a year. On the first day, search
already holds the last week from Google and Cloudflare; AWS and GitHub start then.

- **Who may search**: active members of the teams under `siem.searchers`.
  Jumpstart's staff can't, unless `jumpstart_staff_search` is true.
- **Every search is recorded**, in the app for all searchers to see and in an
  archive where nobody can delete it.
- **How people are matched**: by work email in AWS, Google and Cloudflare, and by
  `people[].github` in GitHub. You can also search a GitHub login the file doesn't
  know (`github:<login>`), an IAM user (`aws:<name>`) or `aws-root`.
- **What it leaves out**: what programs do, API tokens included; GitHub pushes,
  pull requests and code; Cloudflare Access sign-ins; and email, files and chat.
  Reading in AWS shows as one line an hour for each kind.

### Telling your people

Tell everyone that their work accounts are logged and can be searched, before
turning this on. Some places require it: New York asks for written notice when
someone is hired and a posted one, and the UK's regulator says workers must be
told. A paragraph in the handbook covers most cases; check with a lawyer for where
your people live. To have the alerts without search, set `person_search: false`:
then nothing about people is kept for searching.

## Connecting the systems

AWS connects by itself. At the `free` scale there is no organization trail, so the
AWS rules have nothing to read; the other three work the same.

GitHub connects by itself too, through [your GitHub access app](github-access.md). After
the pull request that turns the SIEM on, the applies let it in, and your app's webhook
points at it, so a change in GitHub arrives within seconds. If you made the app
by hand, its webhook may be off: the SIEM then sees changes within 10 minutes. [Turn it
on](#github-through-an-app-made-by-hand) to hear at once, and to see who did it.

The app's SIEM page walks you through the other two after the first apply. All of it is
read-only, and only your own account holds the credentials:

| System | Credential | May read |
| --- | --- | --- |
| GitHub | None of its own. Your GitHub access app gives it a token for an hour | Organization administration and members, repository administration and metadata. No code |
| Google | No key: a service account that only the SIEM's AWS role can use | Admin and sign-in audit reports |
| Cloudflare | An API token | Account settings, which holds the audit log |

The setup scripts in [`modules/aws-siem/setup`](../modules/aws-siem/setup) store
them encrypted in Parameter Store, in the log account, under `/jumpstart/siem/`.
They never pass through Terraform. Deleting one disconnects that system.

**You can check a script before you run it.** The app gives you two commands. The first
downloads the script from one exact commit of this repo, which can't change later, and
deletes the file if its checksum is wrong. The second runs it. Read the file in between,
or follow the app's link to it. In AWS, `connect.sh` needs only `ssm:PutParameter` on
`/jumpstart/siem/*` in the log account, so you don't have to be an administrator.

**Cloudflare without a script:** in the log account's
[Parameter Store](https://console.aws.amazon.com/systems-manager/parameters/create),
create `/jumpstart/siem/cloudflare` as a SecureString with the value
`{"token": "<the token>", "account_id": "<your Cloudflare account ID>"}`.

If the SIEM's page says your GitHub access app doesn't let it in, one of those applies
hasn't run yet, or your `foundation/github-access` is older than the SIEM's part of it:
copy `for_siem` and what it reads from the
[starter](../starter/infra/foundation/github-access/main.tf).

### GitHub, through an app made by hand

Only a person can turn on an app's webhook. In your organization's settings, open
**GitHub Apps**, then your access app:

1. Under **Webhook**, check **Active**, put in `https://example.com`, and save. Within an hour
   the SIEM puts its own address and a secret there.
2. Under **Permissions & events**, subscribe to **Member**, **Membership**, **Organization**,
   **Repository**, **Repository ruleset**, **Branch protection rule**, **Team** and
   **Deploy key**.

It asks for no permission the app doesn't have for Terraform already.

## What it adds to your account

Everything runs in the account that holds your logs: four small Lambda functions, a
table for person search, and a role that lets Jumpstart's app run searches and
nothing else. Raw events are kept in the log archive, under `siem/`, locked and
retained like CloudTrail's.

Expect about $1 to $5 a month in AWS costs for a small company. Logging every S3
object read or write (`logs.trail_data_events`) makes it read far more, so expect
more there.

## Turning it off

Set `features.security.siem: false`. The next apply removes the functions, the
table and the role. What is in the archive stays until its retention ends. Then
delete what Terraform didn't make: the Cloudflare token, the Google delegation and the
parameters under `/jumpstart/siem`.
