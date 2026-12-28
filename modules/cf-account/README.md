<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# cf-account

Your domain's security settings on Cloudflare, dashboard members, and Google sign-in for internal apps.

## Cost

**$0** a month.

What can add to it:

- Zero Trust sign-in is free for 50 people. Above that it is $7 a person
- `cloudflare.plan: pro` is $25 a month, or $20 paid yearly. Business is $250, or $200 paid yearly

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-bootstrap`](../aws-bootstrap/README.md): keeps its Terraform state, and signs CI in
- A Cloudflare account, with your domain's nameservers pointed at it
- A Google SAML app or OAuth client made by hand, for sign-in

Only for some settings:

- [`gws-identity`](../gws-identity/README.md): Google sign-in for internal apps, which goes by its groups

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
