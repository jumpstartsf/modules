# Cloudflare: what to know before you change a site

For people and coding agents. Your static sites run on Cloudflare Pages. They are
listed under `sites` in [jumpstart.yaml](jumpstart.yaml), and the
`foundation/cloudflare` stack makes them.

An app with an API or a database isn't a site. It is a service with `type: cloudflare`, which
does release like the others: see
[web apps on Cloudflare](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/cloudflare-apps.md).

## Sites don't release like services

| | A service | A static site |
| --- | --- | --- |
| A merge to `main` | Goes to dev | **Goes live**, unless the site has `deploys_from: release` |
| To production | A release tag, with the image dev ran | The same merge |
| Tried first in | dev | The pull request's preview URL |
| Rolled back by | Deploying an earlier tag | "Rollback to this deployment" on an earlier one, in the Pages project |

So review a site's pull request on its preview URL, because nothing comes after the
merge. After a rollback, revert the change on `main` too: the next merge builds all
of `main` and brings it back.

Never make a `production` branch, or any other branch that decides what is live.
`main` is the only long-lived branch, and a release is a tag on it.

## If a site needs a release step

By default there is none. To add one, in this order:

1. Give the site a second entry for dev, such as
   `web-dev: { repo: web, host: web-dev.<domain> }`. It deploys on every merge.
2. Set `deploys_from: release` on the live entry. From then on a merge doesn't change
   it, and what is live stays up.
3. Add a workflow that runs on release tags, builds the tagged commit and uploads it:

   ```
   npx wrangler pages deploy dist --project-name <prefix>-web --branch main \
     --commit-hash "$GITHUB_SHA"
   ```

   `--branch` must be the site's `branch`. With any other name the upload succeeds
   but becomes a preview, and the live site doesn't change.

The workflow needs a Cloudflare API token with only Account > Cloudflare Pages > Edit.
A token can't be limited to one site, so this one can change them all. Keep it in a
GitHub environment that only release tags can use, never as a repository secret.

## Settings and secrets

- **Dev and live are separate Pages projects.** Each has its own variables, storage and
  secrets, which is what lets both run the same commit.
- **Read settings when the site runs, not when it builds.** A value the build puts in
  the files, such as a `VITE_` variable, is public, and is the same wherever that build
  goes.
- **A changed variable or secret waits for the next deploy.** After the apply, deploy
  the site again, or it keeps the old value.
- **Previews get no variables, storage or secrets.** The site has to work, or say what
  is missing, without them.
- Change settings in Terraform, never in the dashboard. The next apply undoes those.

## Setup and limits

- **Link GitHub first.** Before the first site, connect Cloudflare to GitHub once from
  the dashboard (Workers & Pages > Create > Pages > Connect to Git) and give its GitHub
  app the site's repo. Give it each new site's repo too. Otherwise the apply fails with
  an error about your "Pages Git installation".
- **Don't recreate a project to change it.** That drops its domain, secrets and past
  deployments. Treat a plan that replaces a Pages project as a mistake.
- **A new site's first apply can fail** with "domain does not belong to zone". Add it
  with `protect: none`, then change that in a second pull request.
- **Previews are public** until Google sign-in for Cloudflare is set up. After that they
  need a sign-in, unless the site has `protect: none`.
- **`protect: all` blocks machines too:** webhooks, uptime checks and scheduled jobs
  can't sign in with Google.
- **Bot Fight Mode can block your own scripts** on your domain. It doesn't cover the
  site's `<prefix>-<site>.pages.dev` address, so machines can call that one.
- **Hosts one level deep only.** The free certificate covers `docs.<domain>`, not
  `v2.docs.<domain>`.
- **The Free plan has 500 builds a month**, and every push to a pull request with
  previews is one.
