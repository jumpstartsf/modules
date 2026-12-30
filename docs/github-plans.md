# GitHub plans

Jumpstart works on every GitHub plan, but what GitHub enforces in your private repos
depends on it:

| In private repos | Free | Team | Enterprise |
| --- | --- | --- | --- |
| Changes reach `main` only through a pull request whose checks pass | no | yes | yes |
| Only your GitHub access app creates release tags, and nobody moves one | no | yes | yes |
| Secrets that only runs on `main` or a release tag can read | no | yes | yes |
| Someone approves each deployment | no | no | yes |

Public repos get all of it on every plan.

Set your plan as `github.plan` in `infra/jumpstart.yaml`. Free is fine while you set things
up. Move to Team before production runs anything: on Free, anyone who can push to your
infra repo can change your whole cloud.

## Moving from Free to Team

On Free, AWS trusts workflow runs on `main` and on release tags. On a paid plan it trusts
your GitHub environments instead: `infra` for `main`, and `infra-prod` for releases.
Changing both sides at once would lock CI out, so `moving_from_free` lets AWS trust both
while you change over.

1. **Upgrade the organization** in its GitHub settings, under Billing and licensing.
2. **Turn the rules on.** In `infra-apply.yml`, check that the job for `main` passes
   `skip_stacks: ""`, so CI also applies the bootstrap stack, which holds its own roles. In
   `infra/jumpstart.yaml`, remove `unenforced_main_ok` and set:

   ```yaml
   github:
     plan: team
     moving_from_free: true
   ```

   Merge it. This protects `main` and the release tags in every repo, creates the
   environments, and lets AWS trust them. Check two things first:
   - Pull requests now wait for every check in `ci.required_checks` and in each repo's
     `required_checks`, so each of those has to run on every pull request.
   - If an app other than your [GitHub access app](github-access.md) makes release tags, add its ID to
     `github.tag_ruleset.bypass_app_ids`, and install it on every repo in
     `github.repos`. GitHub refuses the rule for an app that isn't on the repo.
3. **Switch over.** When that apply is green, open one pull request that removes
   `moving_from_free` and passes `infra` in every workflow job that passes
   `environment: ""` (`infra-prod` in the job that applies a release, `release` in the job that tags one, and
   `access` in the access workflows). Check that `infra-apply.yml` and
   `infra-nightly.yml` name the write key the way the
   [starter's](../starter/.github/workflows/infra-apply.yml) do, then merge it. If a job
   for `main` still passes `""`, its apply stops before AWS stops trusting it.
4. **Delete the old keys.** That apply copies the
   [write keys](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/guide.md#write-keys)
   into the `infra` environment, and its summary links to the page where you delete the
   repo's own copies.

Until step 3 every plan of the `github` stack reminds you that AWS still trusts both.
