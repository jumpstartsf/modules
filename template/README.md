<img src="https://raw.githubusercontent.com/jumpstartsf/modules/main/.github/assets/logo.svg" width="56" alt="">

# Jumpstart starter

**Your company's AWS, GitHub, Google and Cloudflare setup, as one repo.**

[Website](https://sundeepbath.com) · [Modules](https://github.com/jumpstartsf/modules) · [Guides](https://github.com/jumpstartsf/modules/blob/main/docs/README.md) · [Talk to us](https://sundeepbath.com/#talk)

Press **Use this template** to get your own copy: your setup as code, a dev container, and sample
services in Node, Python, Go and Rust, plus a web app for Cloudflare.

Nothing runs in a new copy. The workflows wait in `.github.off/`, where GitHub ignores them, until
[you turn them on](#set-up-your-cloud).

## What's inside

| Folder | What it holds |
| --- | --- |
| `infra/` | `jumpstart.yaml`, the one file that describes your company, and the Terraform that applies it. [How it works](infra/README.md) |
| `.github.off/` | The workflows that plan, apply, deploy and release |
| `.devcontainer/` | The dev container: tools, Postgres and the `dev` commands |
| `samples/` | [The same small service in four languages, and as a web app on Cloudflare](samples/README.md) |

## Write code

You need Docker, and no cloud account.

1. Copy the sample in your language: `cp -R samples/node services/api`. For another language
   than Node, change `1-node` in `.devcontainer/Dockerfile` too.
2. Open the repo in VS Code and choose **Reopen in Container**.
3. Run `dev up` to start the service on port 8080, and `dev test` to test it.

[The dev setup guide](https://github.com/jumpstartsf/modules/blob/main/docs/dev-setup.md) has the rest.

## Set up your cloud

The easy way is with us: [say hello](https://sundeepbath.com/#talk), and Jumpstart's setup
guide fills in this repo and connects each system with you.

By hand, you need to know AWS, Terraform and GitHub well:

1. **Describe your company** in `infra/jumpstart.yaml`: replace every `<...>`. Here is a
   [complete example](https://github.com/jumpstartsf/modules/blob/main/examples/acme/jumpstart.yaml).
   If you already use AWS, Google, GitHub or Cloudflare, read
   [this first](https://github.com/jumpstartsf/modules/blob/main/docs/existing-setup.md).
2. **Create the state bucket and CI's roles.** As an admin of your AWS management account, apply
   `infra/foundation/bootstrap` with its `backend "s3" {}` line commented out. Fill in the two
   `<...>` in every `backend.hcl`, put the line back, and run
   `terraform init -backend-config=backend.hcl -migrate-state`.
3. **Create your GitHub app.** Apply `infra/foundation/github-access`, open the `setup_url` it prints as an
   owner of your GitHub organization, and click through. Then apply it again.
   [More on the app](https://github.com/jumpstartsf/modules/blob/main/docs/github-access.md).
4. **Fill in the workflows:** `grep -rn '<' .github.off` shows what is left to replace.
5. **Give GitHub what the workflows read:** the variables `AWS_MGMT_ACCOUNT_ID` and `AWS_REGION`,
   and the Cloudflare and Google secrets named in `infra-plan.yml` and `infra-apply.yml`.
6. **Turn the workflows on**, in a pull request: `git mv .github.off .github`. From then on, a
   merge that changes `infra/` applies it.

Google sign-in for AWS and Cloudflare also takes a few steps in their own consoles.

## Updates

Your copy is yours, and nothing here changes it later. It calls Jumpstart's modules and
workflows at an exact release, which nobody can change under you. With
[managed upkeep](https://github.com/jumpstartsf/modules/blob/main/docs/updates.md), a pull
request moves them to the newest one each week. By yourself, change the `?ref=` and `@` versions
to a newer [modules](https://github.com/jumpstartsf/modules/releases),
[workflows](https://github.com/jumpstartsf/reusable-workflows/releases) and
[GitHub access app](https://github.com/jumpstartsf/github-access-app/releases) release.

This template is published from
[`starter/`](https://github.com/jumpstartsf/modules/tree/main/starter) with every release of the
modules, so propose changes there. The files are under the
[Elastic License 2.0](https://github.com/jumpstartsf/modules/blob/main/LICENSE): use and change
them for your company, but don't offer them to others as a hosted or managed service.
