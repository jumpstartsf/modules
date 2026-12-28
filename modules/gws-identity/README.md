<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# gws-identity

Google users, groups and admin roles. Works with Google Workspace and Cloud Identity Free.

## Cost

**$0, plus $7 a person on Google Workspace ($0 on Cloud Identity Free)** a month.

What can add to it:

- Google Workspace is $7 a person on Business Starter, $14 on Standard and $22 on Plus
- Cloud Identity Free is $0 for about 50 people, without Gmail

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-bootstrap`](../aws-bootstrap/README.md): keeps its Terraform state, and signs CI in
- Google Workspace or Cloud Identity Free on your domain
- A Google Cloud service account that may manage users. The setup guide's script makes it

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
