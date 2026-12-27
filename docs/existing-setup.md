# Bringing an existing setup

For a company that already uses AWS, Google, GitHub or Cloudflare. You see what
Jumpstart would change before anything does, and it keeps every setting you have
until you ask for something else.

```yaml
# infra/jumpstart.yaml
existing_setup: true
```

Leave it on for good. Turning it off later moves accounts and resets settings to
Jumpstart's defaults.

## What happens

1. Setup opens a pull request with your `jumpstart.yaml`. Nothing is merged.
2. You run the AWS script once. It adds the state bucket and the roles CI signs
   in with to your management account, next to what's there. With them, the pull
   request can read your accounts.
3. A comment on the pull request says what would change, starting with
   **Your existing setup**: what would be removed, what would change, what stays
   the same, and what isn't touched.
4. To keep something, change `jumpstart.yaml` and push. The comment updates.
5. Merging applies it. If something you have would be removed, the apply stops
   there until someone runs it by hand with `allow_destroy`.

Stacks that work inside Jumpstart's new AWS accounts are planned after the first
apply, because those accounts don't exist yet.

## What it does with what you have

| | Kept as it is | Added | Follows `jumpstart.yaml` |
|---|---|---|---|
| **AWS** | Your accounts, OUs, policies and the services you trust in the organization | Accounts for Jumpstart's environments, in a **Jumpstart** OU with its guardrails | |
| **AWS sign-in** | Your identity source, users, groups and permission sets | Groups and permission sets for the teams | Names of the people you list |
| **Google** | Everyone you don't list. For those you list: aliases, phones, OU, custom fields | Groups for the teams, and a field for the GitHub username | Names of the people you list |
| **GitHub** | Your organization's settings, other repos, teams and members. For the repos you list: settings, topics, collaborators | Teams, rulesets on the repos you list, environments | Whether each person you list is an owner or a member |
| **Cloudflare** | Settings of the zones you list, DNS records, other zones and members | What you list under `cloudflare` | Roles of the people you list |

GuardDuty, the personal sandbox accounts and the nightly list of resources
Terraform doesn't manage start off, because they would reach into what you had
before. Set them in `jumpstart.yaml` to turn them on. All the defaults this
changes are under `existing` in
[`defaults.yaml`](../modules/config/defaults.yaml).

## Good to know

- **Use a new repo for the infrastructure code**, such as `infra`. The repos
  under `github.repos` get Jumpstart's rulesets, so list the others when their
  teams are ready.
- **Your workloads stay where they are.** Jumpstart's environments are new
  accounts. Using one of your current accounts as an environment isn't supported,
  and its guardrails don't cover them. Move workloads over when it suits you.
- **The audit log covers every account.** From the startup scale up, one
  CloudTrail trail records the whole organization, your current accounts
  included. If you already have a trail, AWS charges for the second copy; turn
  Jumpstart's off with `features: { logs: { org_trail: false } }`.
- **Your current accounts keep their own access.** Teams get roles in
  Jumpstart's accounts only. Existing IAM users, access keys and app secrets
  aren't found, rotated or removed.
- **People are matched by email** in Google and AWS, and by username in GitHub.
  Someone whose address differs would get a second account, which the comment
  shows as one they gain.
- **Terraform you already have** keeps managing what it manages. Don't list the
  same repo or zone in both.
