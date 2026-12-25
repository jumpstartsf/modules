# GitHub plans

Jumpstart works on every GitHub plan, but what GitHub enforces in your private repos
depends on it:

| In private repos | Free | Team | Enterprise |
| --- | --- | --- | --- |
| Changes reach `main` only through a pull request whose checks pass | no | yes | yes |
| Only your release app creates release tags, and nobody moves one | no | yes | yes |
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
2. **Turn the rules on.** In `infra/jumpstart.yaml`, remove `unenforced_main_ok` and set:

   ```yaml
   github:
     plan: team
     moving_from_free: true
   ```

   Merge it. This protects `main` and the release tags in every repo, and creates the
   environments. Check two things first:
   - Pull requests now wait for every check in `ci.required_checks` and in each repo's
     `required_checks`, so each of those has to run on every pull request.
   - If an app other than `release_app_id` makes release tags, add its ID to
     `github.tag_ruleset.bypass_app_ids`.
3. **Apply the bootstrap stack again**, so the management account trusts the environments
   too.
4. **Switch the workflows.** Add the write credentials as secrets of the `infra`
   environment, and those production needs to `infra-prod`. In the workflows that pass
   `environment: ""`, pass `infra` instead, or `infra-prod` for the release job. Merge,
   and check that the next apply is green.
5. **Finish.** Remove `moving_from_free`, merge, and apply the bootstrap stack once more.
   Then delete the write credentials from the repository's own secrets.

Until step 5 every plan of the `github` stack reminds you that AWS still trusts both.
