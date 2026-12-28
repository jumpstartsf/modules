<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# cf-tunnel

[Apps on your own machines](../../docs/tunnels.md), published through Cloudflare Tunnels.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$0** a month.

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`cf-account`](../cf-account/README.md): your domain, and Google sign-in for internal apps
- A machine of your own that is always on, or two so that one can restart

In order, with what those need: `aws-bootstrap`, `cf-account`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
