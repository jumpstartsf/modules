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
| Starts when | A merge touches the service or `infra/` | The release workflow makes a `v*` tag |
| Image | Built, tested and scanned in that run | Copied from dev's registry, unchanged |
| Infrastructure (`envs/<env>`, `services/<service>/<env>`) | Applied from the `infra` GitHub environment | Applied from `infra-prod`, on the tag |
| Who may deploy | Workflows on `main` | Workflows on a release tag |

For a long-lived staging environment, add one named `staging` with
`deploys_from: main`. With two or more environments deploying from main, set
`releases.source_env` to the one production's images come from. `keep_images` must
be 10 or more.

**Infrastructure follows its folder.** `envs/prod` and `services/api/prod` belong to
prod, and `envs/dev` to dev, so keep the environment's name as a folder in the path.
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
4. **Production deploys.** The tag applies prod's infrastructure and rolls out each
   service. A plan that destroys or replaces something stops and asks, as on main.

## Rolling back, hotfixes and redeploys

- **Roll back a service:** in Actions, open `deploy <service>`, choose "Run
  workflow", and pick the earlier release tag.
- **Roll back prod's infrastructure:** run `infra apply` by hand on the earlier
  release tag. If that removes something, the plan stops; read it, then run again
  with `allow_destroy`. Fixing forward is usually safer.
- **Hotfix:** fix it on `main` through a pull request, let dev deploy it, then
  release the next patch version. There are no release branches.
- **Redeploy the current release:** run the workflow by hand on that tag.
- **Redeploy dev:** run it by hand on `main`. This builds a new image.
- **[Drift](drift.md):** every night, dev's infrastructure is checked against `main`
  and prod's against the latest release. A GitHub issue tells your admins what differs.

## What this guarantees

- Nothing merges to `main` unless each service it touches built, passed its tests
  and scanned clean.
- Prod runs only images that dev ran, and only infrastructure code that applied
  cleanly to dev.
- Only the release app can create release tags, once `github.release_app_id` is set,
  and nobody can move or delete one.
- Prod's accounts trust only workflows running on a release tag. Admins can't bypass
  that.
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
- **The release pull request is the approval.** On GitHub Enterprise you can also add
  required reviewers to `prod` and `infra-prod`.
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
   app can create release tags. Until then, the plan warns `release_tags_guarded`.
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

**Moving an older setup to releases.** Order matters, because prod's account stops
trusting `infra` along the way:

1. In one pull request, bump the modules and copy the new `infra-apply.yml`,
   `infra-nightly.yml` and `release.yml` from the starter.
2. Merge it, and wait for a green apply.
3. Cut a release to apply prod's stacks.
