<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# env-vpc

An environment's own [network](../../docs/golden-paths.md#an-environments-network), for its load balancer, containers and databases.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$0** a month.

| What | A month | Price |
| --- | --- | --- |
| Network, subnets, routes and internet gateway | $0 | Free |
| Private links to S3 and DynamoDB | $0 | Gateway endpoints are free |
| Flow logs | $0 | Off until growth |
| Link to the hub | $0 | Off until enterprise, then $0.05 an hour |

What raises it:

- `logs.flow_logs` (growth): by the GB
- `network.mode: hub` (enterprise): about $180 a month for the whole organization, for a Transit Gateway and two NAT gateways

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-organization`](../aws-organization/README.md): the environment's account
- With `network.mode: hub`, a Transit Gateway of your own. Jumpstart has no module for the hub yet

Only for some settings:

- [`aws-log-archive`](../aws-log-archive/README.md): where flow logs go (`logs.flow_logs`, on from growth)

In order, with what those need: `aws-bootstrap`, `aws-organization`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
