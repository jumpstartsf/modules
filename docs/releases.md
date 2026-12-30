# Releases

Ship to dev on every merge, and to production when you choose. Every merge to
`main` builds each changed service once, tests and scans that image, and deploys it
to dev. A **release** is a version tag (`vX.Y.Z`) on a commit of `main`: it puts the
exact image dev ran into production, along with production's infrastructure at that
commit. Nothing is rebuilt.

What you get:

- Production only runs images and infrastructure that already worked in dev.
- Every release is an approved pull request that shows what will change.
- Rolling back is redeploying an earlier tag.
- An emergency fix can [skip the wait](#hotfixes), with one approval.

Because production comes from `main`, keep `main` deployable.

## Which environment deploys what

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
| Starts when | A merge touches the service, or `infra/` beyond its Markdown files | The release workflow makes a `v*` tag |
| Image | Built, tested and scanned in that run | Copied from dev's registry, unchanged |
| Infrastructure (`envs/<env>`, `services/<service>/<env>`) | Applied from the `infra` GitHub environment | Applied from `infra-prod`, on the tag |
| Who may deploy | Workflows on `main` | Workflows on a release tag |

For a long-lived staging environment, add one named `staging` with
`deploys_from: main`. With two or more environments deploying from main, set
`releases.source_env` to the one production's images come from. `keep_images` must
be 10 or more.

**Infrastructure follows its folder.** `envs/prod` and `services/api/prod` belong to
prod, and `envs/dev` to dev, so keep the environment's name as a folder in the path.
Each environment's folder is named after it, and copies
of `envs/dev` make new ones ([an environment's stack](golden-paths.md#an-environments-stack)).
Everything under `foundation/` (accounts, sign-in, GitHub, Cloudflare, logs) belongs
to no environment and applies on every merge to `main`.

## Cutting a release

1. **Open a pull request that changes `release.yaml`.** Set `version`, such as
   `v1.4.0`. To release an earlier commit of main, also set `commit`.
2. **Read the checks.** The pull request shows whether the release can go, and
   comments the plan of each of prod's infrastructure stacks. That is what you're
   approving. `team-admin` has to approve it.
3. **Merge it.** The release is tagged if:
   - the version is new and higher than every earlier one
   - the commit is on `main`
   - every service and the infrastructure deployed cleanly on `main` at that commit.
     It waits up to 30 minutes for runs still going.
   - it has every [hotfix](#hotfixes) production runs
4. **Production deploys.** The tag applies prod's infrastructure and rolls out each
   service. A plan that destroys or replaces something stops and asks, as on main.

## When production is broken

- **A release broke it:** roll back. It is the fastest way, and needs no new code.
- **It needs a fix:** [hotfix](#hotfixes).

## Rolling back and redeploys

- **Roll back a service:** in Actions, open `deploy <service>`, choose "Run
  workflow", and pick the earlier release tag.
- **Roll back prod's infrastructure:** an admin runs `infra apply` by hand on the earlier
  release tag. If that removes something, the plan stops; read it, then run again
  with `allow_destroy`. Fixing forward is usually safer.
- **Redeploy the current release:** run the workflow by hand on that tag.
- **Redeploy dev:** run it by hand on `main`. This builds a new image.
- **[Drift](drift.md):** every night, dev's infrastructure is checked against `main`
  and prod's against the latest release. A GitHub issue tells your admins what differs.

## Hotfixes

A normal release waits for the pull request's checks, `main`, dev and a second
pull request. A hotfix goes from one approved pull request straight to production.
It ships the latest release plus the fix, so nothing else that is waiting on `main`
goes out with it.

1. **Branch from the latest release tag**, not from `main`, and commit only the fix:

   ```
   git fetch origin --tags
   git switch -c fix-login v1.4.0
   ```

2. **Open a pull request to `main`** and get it approved. It needs as many approvals
   as any other, and one of them from an admin of the repo, who approves every
   release. Don't press "Update branch": that brings in the rest of `main`.
3. **Run the `release` workflow.** In Actions, open `release`, choose "Run workflow"
   on `main`, and give the pull request's number and the reason. It doesn't wait for
   checks that are still running. If one has already failed it stops, unless you tick
   "Ship despite failed checks".
4. **It deploys.** The commit is tagged as the next patch version, `v1.4.1`. Each
   service the hotfix changed is built, tested with its `test_command`, scanned and
   deployed to production, and production's infrastructure is applied if `infra/`
   changed. Everything else stays as it is.
5. **Merge the pull request.** Now "Update branch" is fine. The next release is refused
   until `main` has the fix, so it can't be lost. If you fixed it another way on `main`,
   put the line `Hotfix: v1.4.1` in that pull request's description.

| | Normal release | Hotfix |
| --- | --- | --- |
| Ships | Everything on `main` | The latest release and the fix |
| Approvals | The change, then the release | One pull request |
| Runs in dev first | Yes | No |
| Service's test suite | Must pass | Runs on the pull request, not waited for |
| Image started, health checked and scanned | Yes | Yes, once, on the exact image that ships |
| A plan that destroys something | Stops | Stops |

The tag keeps the reason, who approved it, who started it and any failed checks it
shipped despite. To undo a hotfix, roll back to the tag before it. A second hotfix
branches from the first one's tag.

A hotfix can't change what applies only from `main`: everything under `foundation/`.
Merge those changes as usual.

## Apps on Cloudflare

[Apps on Cloudflare Workers](cloudflare-apps.md) release like any other service. What moves from
dev to prod is the app's bundle, which is kept for 90 days, so a commit older than that can't be
released or rolled back to. Their Workers and databases are part of `foundation/`, so a change to
those applies on the merge, for prod too.

## Static sites

Sites on Cloudflare Pages have no release step: a merge to `main` puts them live.
[What to know about Cloudflare sites](../starter/infra/CLOUDFLARE.md) covers that, rolling
one back and adding a release step.

## What this guarantees

A hotfix gives up only the second one: it goes to prod without running in dev.

- Nothing merges to `main` unless each service it touches built, passed its tests
  and scanned clean.
- Prod runs only images that dev ran, and only infrastructure code that applied
  cleanly to dev. Nobody but the pipeline can add an image to a service's registry, and
  only an account's admins can delete one.
- Only the release app can create release tags, once `github.release_app_id` is set,
  and nobody can move or delete one. Until then, only organization owners can, with
  [`strict`](access-requests.md#strict-access).
- Prod's accounts trust only workflows running on a release tag. Admins can't bypass
  that. With `strict`, applying infrastructure there also takes Jumpstart's own apply
  workflow.
- With `strict`, a release can't touch the rest of your cloud. In the management account
  it signs in as `aws-mgmt-terraform-release-role`, which reaches only its own
  environments' state.
- Your workflows hold no AWS keys and no account IDs. CI signs in with GitHub's own
  identity, and the github stack tells each environment which account it uses.

## Limits

- **Infrastructure and services release at the same time.** When a service needs a
  resource the same release adds, release the infrastructure first, or run the
  service's deploy again once it has applied.
- **One version per repo.** A release covers every service in it. A service in another
  repo has its own `release.yaml` and tags.
- **Quick merges can skip a commit.** A newer merge replaces a deploy that is still
  waiting. Nothing is lost, but the skipped commit can't be released; release a later
  one.
- **Old releases need their images.** Past `keep_images`, or the newest 1,000 deploy
  runs, a rollback can't find the image. Release a commit that still has one.
- **You can cancel any run.** To finish a release that was cut off, run it again. More
  on [cancelling a
  run](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/guide.md#cancelling-a-run).
- **The pull request is the approval**, for a release and for a hotfix. On GitHub
  Enterprise you can also add required reviewers to `prod` and `infra-prod`.
- **GitHub Free can't enforce this on private repos.** It has no environments or
  branch rules there, so anyone with write access can push a release tag and deploy
  it. Use GitHub Team or above for anything in production
  ([how to move](github-plans.md#moving-from-free-to-team)). On Free, also pass
  `aws_account_id` and `aws_region` to the deploy jobs.

## Setting it up

For infrastructure, there is nothing to do by hand. The github stack creates the `infra`
and `infra-prod` environments. The apply on `main` then copies the one
[write key](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/guide.md#write-keys)
that prod's stacks need, the Cloudflare token, to `infra-prod`.

For each repo that deploys services:

1. Create a GitHub App for releases with **Contents: read and write**, install it on
   that repo only, and generate a private key.
2. Set `github.release_app_id` (the numeric app ID) in `jumpstart.yaml`, so only this
   app can create release tags. Until then, organization owners create them by hand, or
   without `strict` anyone with write access can, and the plan warns
   `release_tags_guarded`.
   Install the app first: GitHub refuses the rule for an app that isn't on the repo.
   The app may tag only in repos that deploy a service from release tags or set
   `auto_release`. If your infrastructure repo has neither, install the app on every
   repo and add its ID to `github.tag_ruleset.bypass_app_ids` too.
3. Add the variable `RELEASE_APP_CLIENT_ID` to the repo, and the secret
   `RELEASE_APP_PRIVATE_KEY` to its `release` environment. Never make the key a
   repository secret, which pull requests can read.
4. Copy [`starter/release.yaml`](../starter/release.yaml) to the repo's root and
   [`release.yml`](../starter/.github/workflows/release.yml) to its workflows.
5. Apply the github stack. It creates the `dev`, `prod` and `release` environments and
   their account variables.

**Adding hotfixes to an older setup.** Copy `release.yml` and `infra-apply.yml` from the
starter again, and in each `deploy-<service>.yml` the `build`, `release` and `prod` jobs,
with the service's own folders under `paths`. A hotfix runs the workflows of the release
it is based on, so it works from the first release that has them.

**Moving an older setup to releases.** Order matters, because prod's account stops
trusting `infra` along the way:

1. In one pull request, bump the modules and copy the new `infra-apply.yml`,
   `infra-nightly.yml` and `release.yml` from the starter.
2. Merge it, and wait for a green apply.
3. Cut a release to apply prod's stacks.
