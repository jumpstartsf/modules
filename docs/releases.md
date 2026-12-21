# Releases

`main` is the working staging line. Every merge builds each changed service
once, tests and scans that image, and deploys it to the environments that
deploy from main (`dev` by default). It also applies every infra stack
except prod's. So main always has to be deployable.

Production runs a **release**: a version tag (`vX.Y.Z`) on a commit of main.
A release never rebuilds anything. Each service in prod gets the exact image,
by digest, that dev built, tested and ran for that commit, and prod's infra
stacks get the code at that commit, which already applied cleanly to dev.

## Which environment deploys what

Each environment in `infra/jumpstart.yaml` deploys from `main` or from
release tags:

```yaml
environments:
  prod: { protected: true }                # deploys_from: release (the default for protected envs)
  dev:  { protected: false }               # deploys_from: main (the default for the rest)
  # qa: { deploys_from: main }

releases:
  source_env: null      # where released images come from; null = the one env that deploys from main
  keep_images: 100      # images source_env keeps per service, so older releases can still be deployed
  environment: release  # GitHub environment (main only) that holds the release app's key
```

| | Deploys from main (dev) | Deploys from release tags (prod) |
| --- | --- | --- |
| Trigger | A merge that touches the service or `infra/` | A `v*` tag made by the release workflow |
| Image | Built, tested and scanned in that run | Copied by digest from the source env's ECR |
| Infra stacks (`envs/<env>`, `services/<service>/<env>`) | Applied by `infra-apply.yml` from the `infra` environment | Applied by `infra-apply.yml` from the `infra-prod` environment, on the tag |
| GitHub environments | Deploy from branch `main` only | Deploy from tags matching `github.tag_ruleset.patterns` only |
| AWS deploy role trusts | Its own GitHub environment | Its own GitHub environment, and may pull from the source env's repository |
| AWS Terraform apply role trusts | `infra` | `infra-prod` only |

A client that wants a long-lived staging environment between dev and prod can
name an environment `staging` with `deploys_from: main`. With two or more
environments deploying from main, set `releases.source_env` to the one prod's
images come from.

The config rejects:

- a `deploys_from` other than `main` or `release`
- a release env when the source env is missing or doesn't deploy from main
- a service that runs in a release env but not in the source env
- a `keep_images` below 10

## Infrastructure releases

A stack belongs to an environment when one of its path segments is the
environment's name: `envs/prod` and `services/api/prod` are prod's,
`envs/dev` is dev's. Name every env stack this way, because the apply picks
stacks by path. A stack with no env segment (everything under
`foundation/`, and `aws-network/shared`) is a foundation stack.

| Stacks | Applied when | From | Signs in to |
| --- | --- | --- | --- |
| Foundation, and envs that deploy from main | A merge to main touching `infra/` | `infra` (main only), with `skip_envs: prod` | The management account, and each member account a stack touches |
| Envs that deploy from release tags | A release tag, once infra-apply's run on main at that commit succeeded | `infra-prod` (release tags only), with `only_envs: prod` | The management account, and prod's account |

The prod account's Terraform roles are created by the `prod` StackSet, whose
apply role trusts only `environment:infra-prod`. So a workflow running from
main can't apply to prod, even by hand. The management account's apply role
trusts both `infra` and `infra-prod`, because it holds every stack's state
and the plan reads remote state there.

Foundation stacks (organization, SSO, GitHub, Cloudflare, logs) still apply
from main. They change access and guardrails for every account at once and
don't belong to one environment, and approved access has to land in minutes.
Their changes are reviewed in the PR, like any merge.

## Environment variables

There are no AWS keys anywhere. CI signs in with GitHub OIDC, so each GitHub
environment needs only which account and region it works in. The github
stack sets these as environment variables, with account IDs read from the
aws-org stack's state:

| Environment | Variables |
| --- | --- |
| `infra`, `infra-prod` | `AWS_ACCOUNT_ID` (management), `AWS_REGION` |
| `dev` (deploys from main) | `AWS_ACCOUNT_ID` (dev-workloads), `AWS_REGION` |
| `prod` (deploys from release tags) | `AWS_ACCOUNT_ID` (prod-workloads), `AWS_REGION`, `SOURCE_ENVIRONMENT` (`dev`), `SOURCE_AWS_ACCOUNT_ID` (dev-workloads) |
| Repository (ci repo only) | `AWS_MGMT_ACCOUNT_ID`, `AWS_REGION`, for jobs outside any environment (PR plans) |

The reusable workflows read them when their account and region inputs are
empty, so the client's workflows carry no account IDs. An input still wins
when set. Secrets stay manual: the write credentials (`CLOUDFLARE_API_TOKEN`,
the GitHub App) are environment secrets, and Terraform never holds them.

## Cutting a release

1. **Open a PR that changes `release.yaml`** at the repo root. Set `version`
   (for example `v1.4.0`). To release an earlier commit of main than the one
   the PR merges as, also set `commit`. CODEOWNERS sends the PR to
   `team-admin`, and the default-branch ruleset needs their approval.
2. **Read the checks on the PR.** `release.yml` runs the same checks the
   merge will (below) without tagging anything, and comments the plan of
   each of prod's infra stacks at that commit. Those comments are what prod's
   infrastructure will get. The approval is for exactly that.
3. **Merge it.** `release.yml` calls Jumpstart's `release-tag` workflow,
   which refuses unless:
   - it runs on main
   - the version is semver, new, and higher than every existing release tag
   - the commit is on main
   - every deploy workflow and `infra-apply.yml` (each one that calls
     `release-resolve.yml`) succeeded on main at that commit, or at the
     newest earlier commit it ran on. It waits up to 30 minutes for runs
     still going.

   Then the release GitHub App creates the tag and a GitHub release with
   generated notes. Re-running it after the tag exists on the same commit
   changes nothing.
4. **The tag releases prod.** Two things run on it at once:
   - `infra-apply.yml` checks again that its run on main at that commit
     succeeded, then applies prod's stacks from `infra-prod`. A plan that
     destroys or replaces anything stops, as on main.
   - In each `deploy-<service>.yml`, the `release` job finds the newest run
     of that workflow on main at the tagged commit or an earlier one. That
     covers services the commit didn't touch, because their newest earlier
     run is the one dev is still running. The run must have succeeded. The
     `prod` job then signs in to prod's account, copies that run's image
     from dev's ECR into prod's by digest, and rolls it out.

## Rolling back, hotfixes and redeploys

- **Roll back a service:** in Actions, open `deploy <service>`, choose "Run
  workflow", and pick the earlier release tag. The same image is deployed
  again.
- **Roll back prod's infra:** run `infra apply` by hand on the earlier
  release tag. If that removes something a later release added, the plan
  stops; run it again with `allow_destroy` once you've read the plan.
  Usually a fix-forward release is safer.
- **Hotfix:** fix it on main through a PR, let dev deploy it, then cut the
  next patch version. There are no release branches: every release is a
  commit of main that dev ran.
- **Redeploy the current release:** run the workflow by hand on that tag.
- **Redeploy dev:** run it by hand on main. This rebuilds main's head.
- **Drift:** the nightly run plans main's stacks at main and prod's at the
  latest release, and fails when either has drifted.

## What this guarantees

- Nothing merges to main unless each service it touches built, passed its
  tests and scanned clean. Each `"<service> ready"` check is required by the
  repo's ruleset and reports on every PR.
- Prod runs only images that dev ran, identified by digest, and only infra
  code that applied cleanly to dev.
- Only the release app can create release tags, once `github.release_app_id`
  is set. Nobody can move or delete one: the tag ruleset blocks updates and
  deletion for everyone but the bypassing apps.
- Prod's GitHub environments (`prod`, `infra-prod`) accept deployments from
  release tags only, and prod's deploy and Terraform roles trust only those
  environments. Admins can't bypass environment rules.
- A release needs a reviewed PR from `team-admin`. The release app's private
  key lives in the `release` environment, which only main can use, because
  pull requests can read repository secrets.

## Limits

- **Foundation stacks aren't released.** Organization, SSO, GitHub,
  Cloudflare and logs changes apply to every account when they merge to
  main. Only env stacks are released.
- **Env stacks are found by path.** A prod stack without `prod` as a path
  segment (say `envs/production`) would apply from main, and fail, since
  prod's account doesn't trust main. Keep the env name as a segment.
- **Infra and services release at the same time.** On a tag, the infra apply
  and the service deploys run in parallel. When a service needs a resource
  that the same release adds (a new secret, a queue), release the infra
  change first and the service change in the next release, or re-run the
  service's deploy on the tag once the infra applied.
- **One version line per repo.** A release covers every service in that
  repo. A service in another repo has its own `release.yaml` and tags.
- **Quick merges can skip a commit.** Deploys to an environment run one at a
  time, and a newer merge replaces a deploy still waiting, which ends
  cancelled. The newer one holds the older one's changes, so nothing is lost,
  but a commit whose deploy was cancelled can't be released; release a later
  one. Infra applies are different: each one waiting gets its turn, because
  two applies don't always cover the same stacks.
- **Any run can be cancelled.** An apply stops cleanly and says which stacks
  it never reached, ECS finishes a rollout by itself, and a release that was
  cut off is finished by re-running it (reusable-workflows' README,
  "Cancelling a run").
- **Old releases need their images.** The source env keeps `keep_images`
  images per service, and the search looks at the newest 1,000 runs of a
  deploy workflow on main. Past that, a rollback can't find the image. Cut a
  new release from a commit that has one instead.
- **The release PR is the approval.** Required reviewers on environments
  need GitHub Enterprise for private repos, so `prod` and `infra-prod` don't
  pause for one. `team-admin` approves the release PR, with prod's plan on
  it, and nothing else can make a release tag. An Enterprise client could
  also add reviewers to both environments.
- **GitHub Free:** private repos have no environments, no rulesets and no
  environment variables. Deploy and Terraform roles trust refs instead:
  `refs/heads/main` for main and `refs/tags/v*` for prod. Anyone with write
  access can push a release tag and deploy it. Infra reads the repository's
  `AWS_MGMT_ACCOUNT_ID` and `AWS_REGION`, which the github stack still sets;
  deploy jobs need `aws_account_id` and `aws_region` passed in. Use Team or
  above for anything in production.
- **Environment variables in reusable workflows are untested here.** They
  should resolve in a reusable workflow's job that names the environment, as
  environment secrets do. If one comes up empty, the sign-in step stops with
  "No account ID" (or "No management account ID"); pass the input instead.

## Setting it up

For infra, once per client (runbook step 13):

1. The github stack creates `infra` and `infra-prod` with their branch and
   tag policies and variables. Don't create `infra-prod` by hand.
2. Add the write secrets prod's stacks need to `infra-prod` (usually just
   `CLOUDFLARE_API_TOKEN`, for certificates and DNS records). Leave out the
   GitHub App and Google secrets: prod's stacks don't touch GitHub or Google.
3. A client set up before releases covered infra upgrades in this order,
   because once `aws-org` applies, prod's account stops trusting `infra`:
   copy the new `infra-apply.yml`, `infra-nightly.yml` and `release.yml`
   from `starter/.github/workflows/` in the same PR that bumps the module
   tag; have an admin apply `bootstrap` by hand so the management apply role
   trusts `infra-prod`; then merge. The merge applies `aws-org`, whose prod
   StackSet then trusts `infra-prod` only, and `github`, which creates
   `infra-prod` and the variables. Add `infra-prod`'s secrets, then cut a
   release to apply prod's stacks. A new client gets all of this on its
   first applies.

Per code repo that deploys services (runbook step 19):

1. Create a GitHub App for releases. Give it **Contents: read and write**,
   install it on the code repo only, and generate a private key.
2. Set `github.release_app_id` (the numeric app ID) in `jumpstart.yaml`. The
   github stack then lets only this app create release tags. Until it's set,
   the plan warns: `release_tags_guarded`.
3. Add the variable `RELEASE_APP_CLIENT_ID` (its client ID) to the repo, and
   the secret `RELEASE_APP_PRIVATE_KEY` to the repo's `release` environment.
   Never add the key as a repository secret.
4. Copy `starter/release.yaml` to the repo root and
   `starter/.github/workflows/release.yml` to the repo's workflows. The
   starter `CODEOWNERS` already sends `release.yaml` to `team-admin`.
5. The github stack creates the environments (`dev`, `prod`, `release`),
   their branch and tag policies, and their variables. Don't create them by
   hand, and don't set account IDs in the deploy workflows.
