# infra/

Client infrastructure, managed by Jumpstart. Everything client-specific is in
`jumpstart.yaml`; the stacks are thin wrappers around Jumpstart modules pinned
to a release tag.

```
infra/
  jumpstart.yaml        this client's config (the only file you normally edit)
  foundation/           bootstrap, identity, aws-org, aws-sso, logs, security, aws-network, ci-runners, github, cloudflare
  envs/<env>/           spoke VPCs and env baselines
  services/<service>/<env>/  per-service resources, named like the service's code folder
```

Agents (and people new to this repo) start with [AGENTS.md](AGENTS.md).

## CI

The workflows in `.github/workflows/` only pass this client's values to
Jumpstart's reusable workflows (`reusable-workflows`, pinned by commit SHA; Jumpstart's
update PRs move the pin). They hold no account IDs: each
GitHub environment has `AWS_ACCOUNT_ID` and `AWS_REGION` variables, and the
repo `AWS_MGMT_ACCOUNT_ID` and `AWS_REGION`, all set by the `github` stack.
Those two repo variables are created first, before the stack's first run (the
setup guide's config step does it), and the stack imports them.
There are no AWS keys; CI signs in with GitHub OIDC.

- `infra-plan`: every PR touching `infra/` gets a Trivy scan (Terraform and
  committed secrets) and one plan comment per stack.
- `secrets`: the required check `secrets / scan` on every PR. It runs
  gitleaks over every commit in the PR with `.gitleaks.toml` from the base
  branch, so it catches what skipped the pre-commit hook. If it fails, the
  secret is already on GitHub: rotate it.
- `infra-access`: the `access / approval` check on every PR. It passes once
  the teams that `access_policy` names have approved each new or extended
  grant on the PR's latest commit; the grantee never counts.
- `infra-apply`: after merge to `main`, checks every active grant's approvals
  again, then applies every stack except prod's in order from the `infra`
  environment, or only the access stacks (identity, aws-sso, github,
  cloudflare) when the push changed only `people` and `grants`. On a release
  tag, applies prod's stacks (`envs/prod`, `services/<service>/prod`) from
  the `infra-prod` environment, once the run on `main` at that commit
  succeeded. It stops if a plan destroys or replaces anything other than
  access; to let that through, read the plan, then run `infra-apply` by hand
  with `allow_destroy` (and optionally just the stacks concerned), on `main`
  or on the release tag.
- `infra-nightly`: checks grant approvals and re-applies the access stacks
  (removes lapsed grants), then fails if any stack has drifted from the code:
  main's stacks against `main`, prod's against the latest release.
- `jumpstart-modules`: run by the setup guide's AWS script only. It bundles
  Jumpstart's modules with the repo's read-only modules key, as a one-day
  artifact, so the bootstrap stack can be applied from AWS CloudShell
  without copying the key there.
- `infra-access-cleanup`: every Monday, opens a PR that deletes lapsed grant
  lines.
- `access-request`: turns an access portal request into a grants PR, through
  an agent with the `jumpstart-access-request` skill.
- `deploy-<service>`: on a PR, builds, tests and scans the service if it
  changed and reports `<service> ready`, a required check. On `main`, builds
  the image once, tests and scans it, and deploys it to dev. On a release
  tag, deploys to prod the image dev ran for that commit (same digest).
- `release`: on a PR that changes `release.yaml` (repo root), checks the
  release can go and comments the plan of prod's stacks at that commit. When
  the reviewed PR merges, checks that every service and the infra apply
  passed on `main` at that commit, then tags it `vX.Y.Z` and publishes a
  GitHub release. The tag deploys prod and applies prod's stacks.

`main` is the working staging line and must stay deployable; prod only ever
runs a release. Cutting a release, rolling back and the limits:
[docs/releases.md](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/releases.md)
in Jumpstart.

`foundation/bootstrap` is never applied by CI; an admin applies it locally.

Before your first commit, install the hooks once per clone:
`pipx install pre-commit` (or `pip install pre-commit`), then
`pre-commit install` in the repo root. The gitleaks hook in
`.pre-commit-config.yaml` refuses a commit that stages a secret: provider
tokens and keys, and with our rules in `.gitleaks.toml`, typed passwords
and passwords in URLs. It can't catch a secret under a meaningless name, so
secrets live in a secret store, never in the repo. If it fires on a real
secret you already pushed somewhere, rotate it.

Access requests, the access policy and their limits:
[docs/access-requests.md](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/access-requests.md)
in Jumpstart.

CI signs in to each AWS account directly with GitHub OIDC, as that account's
`aws-<scope>-terraform-plan-role` or `-apply-role`. A stack that reaches a
member account declares a provider for it like `foundation/logs/main.tf`
does. Commit every stack's `.terraform.lock.hcl`.

Infra-only checkout: `git clone --filter=blob:none --sparse <repo>` then
`git sparse-checkout set infra`.
