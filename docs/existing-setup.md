# Bringing an existing setup

For a company that already uses AWS, Google, GitHub or Cloudflare. You see what
Jumpstart would change before anything does, and it keeps every setting you have
until you ask for something else.

```yaml
# infra/jumpstart.yaml
existing_setup: true
```

**Not supported: AWS Control Tower.** It manages accounts, units and guardrails
too, and the two would undo each other's work. Don't start with an organization
that uses it ([check here](https://console.aws.amazon.com/controltower/home)).

Leave it on for good. Turning it off later moves accounts and resets settings to
Jumpstart's defaults.

## What happens

1. Setup opens a pull request with your `jumpstart.yaml`. Nothing is merged.
2. You run the AWS script once. It adds the state bucket and the roles CI signs
   in with to your management account, next to what's there. With them, the pull
   request can read your AWS accounts.
3. A comment on the pull request says what would change, starting with
   **Your existing setup**: what would be removed, what would change, what stays
   the same, and what isn't touched.
4. To keep something, change `jumpstart.yaml` and push. The comment updates.
5. Merging applies it. If something you have would be removed, the apply stops
   there until someone runs it by hand with `allow_destroy`.

Stacks that work inside Jumpstart's new AWS accounts are planned after the first
apply, because those accounts don't exist yet.

Pull requests don't sign in to Google, which has no read-only sign-in for what
Terraform manages there. So the comment shows everyone you list as new in Google,
also someone who already has an account. The apply takes that account over and
keeps it.

## What it does with what you have

| | Kept as it is | Added | Follows `jumpstart.yaml` |
|---|---|---|---|
| **AWS** | Your accounts, OUs, policies and the services you trust in the organization | Accounts for Jumpstart's environments, in a **Jumpstart** OU with its guardrails | Which of your accounts are environments, and their guardrails |
| **AWS sign-in** | Your identity source, users, groups and permission sets | Groups and permission sets for the teams | Names of the people you list |
| **Google** | Everyone you don't list. For those you list: aliases, phones, OU, custom fields | Groups for the teams, and a field for the GitHub username | Names of the people you list |
| **GitHub** | Your organization's settings, other repos, teams and members. For the repos you list: settings, topics, collaborators | Teams, rulesets on the repos you list, environments | Whether each person you list is an owner or a member |
| **Cloudflare** | Settings of the zones you list, DNS records, other zones and members | What you list under `cloudflare` | Roles of the people you list |

GuardDuty, the personal sandbox accounts and the nightly list of resources
Terraform doesn't manage start off, because they would reach into what you had
before. Set them in `jumpstart.yaml` to turn them on. All the defaults this
changes are under `existing` in
[`defaults.yaml`](../modules/config/defaults.yaml).

## Using an account you have as an environment

If production already runs in an AWS account of yours, make that account the
`prod` environment instead of a new one:

```yaml
environments:
  prod: { cidr: 10.10.0.0/16, azs: 3, protected: true, account_id: "111122223333" }
  dev:  { cidr: 10.20.0.0/16, azs: 2, protected: false }
```

It has to be a member of your organization
([invite it](https://console.aws.amazon.com/organizations/v2/home/accounts/add/invite)
if it isn't), and can't be the management account. Pick a `cidr` that no VPC in
it uses.

**First, it joins as it is.** It keeps its name, email, OU, policies and
everything that runs in it. It gets CI's plan and apply roles, the permissions
boundary for new roles, Jumpstart's monitoring if that's on, and the sign-in
roles for that environment. Everyone's current access keeps working.

If the account already lets GitHub Actions sign in (its
[identity providers](https://us-east-1.console.aws.amazon.com/iam/home#/identity_providers)
list `token.actions.githubusercontent.com`), add `github_oidc: true`, because an
account can have only one. That provider's audiences must include
`sts.amazonaws.com`. Without the setting, the apply fails and changes nothing in
the account.

**Then, guardrails, in a pull request of their own.** Add `guardrails: true` to
the environment once the first change is applied. The account moves to
**Jumpstart / Adopted**, where Jumpstart's policies apply. The comment on that
pull request says, from the account's last 90 days:

- what it uses that would be blocked: regions outside `client.regions.allowed`,
  the root user, and, in a protected environment, new IAM users and access keys
  and sign-in through any permission set but Jumpstart's
- which policies of its current OU stop applying, and which of your StackSets
  would delete their stacks from it

Existing IAM users and access keys keep working; only new ones are blocked. Fix or
allow what the comment lists, then merge. Until then a warning on every plan says
the account has no guardrails. To undo it, move the account back in
[AWS Organizations](https://console.aws.amazon.com/organizations/v2/home/accounts),
then take `guardrails` out.

The comment can't see everything. Reading data in another region, such as a file
in S3, isn't in the history AWS keeps, so check any region it says the account
pays for.

## Good to know

- **Bringing Terraform of your own?** Plans run only
  [known providers and modules](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/workflows.md#terraform-planyml).
  Pass the others you use, such as `datadog/datadog`, as `extra_providers` and
  `extra_module_sources` in `infra-plan.yml`, `infra-nightly.yml` and `release.yml`.
- **Running copies of the workflows?** CI's roles accept only Jumpstart's plan and
  drift workflows, and with [`strict`](access-requests.md#strict-access) its apply
  workflow, at a release tag. List your copies under `ci: { plan_workflows:
  [...], apply_workflows: [...] }` instead, before you switch to them.
- **Do your stacks manage files or secrets?** A plan reads settings, and no files, tables,
  queues, logs, secrets or encrypted parameters. If a stack has `aws_s3_object`, list its
  bucket under `ci: { plan_buckets: [...] }`. Give a secret its value outside Terraform,
  or with a write-only argument such as `secret_string_wo`.
- **Use a new repo for the infrastructure code**, such as `infra`. The repos
  under `github.repos` get Jumpstart's rulesets, so list the others when their
  teams are ready. [Adding a repo](repos.md) says which ones need it.
- **Your workloads stay where they are.** Jumpstart's environments are new
  accounts unless you name one of yours, as above.
- **The audit log covers every account.** From the startup scale up, one
  CloudTrail trail records the whole organization, your current accounts
  included. If you already have a trail, AWS charges for the second copy; turn
  Jumpstart's off with `features: { logs: { org_trail: false, mgmt_trail: false } }`.
  The [root sign-in alert](access-requests.md#the-root-user) then uses your trail, which
  has to cover the management account and every region.
- **Your other accounts keep their own access.** Teams get roles in
  Jumpstart's accounts and the ones you name as environments. Existing IAM users, access keys and app secrets
  aren't found, rotated or removed.
- **People are matched by email** in Google and AWS, and by username in GitHub.
  Someone whose address differs would get a second account. For AWS, the comment
  shows it as one they gain. For Google, compare the addresses with
  [your users](https://admin.google.com/ac/users) before you merge.
- **Terraform you already have** keeps managing what it manages. Don't list the
  same repo or zone in both.
