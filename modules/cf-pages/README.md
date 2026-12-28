<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# cf-pages

Static sites on Cloudflare Pages, with previews and optional Google sign-in.

## Cost

**$0** a month.

What can add to it:

- Cloudflare's free plan has 500 builds a month. Pro has 5,000

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`cf-account`](../cf-account/README.md): your domain, and Google sign-in for previews
- [`gh-org`](../gh-org/README.md): the repo each site is built from
- [Cloudflare's GitHub app](../../starter/infra/CLOUDFLARE.md) installed on your organization, with the site's repo

In order, with what those need: `aws-bootstrap`, `cf-account`, `aws-organization`, `gh-org`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
