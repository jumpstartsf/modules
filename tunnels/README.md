# Tunnel connectors

Publish an app from your own machine through a Cloudflare Tunnel, with no inbound ports. These
scripts set up the machine; [docs/tunnels.md](../docs/tunnels.md) covers the rest.

- `install-connector.sh` runs `cloudflared` as a service, with the token you paste.
  `--ca <name>=<file>` adds an origin's certificate, and `--upgrade` updates it.
- `rotate.sh <tunnel ID>` cuts off a lost or compromised machine: it gives the tunnel a new secret
  and disconnects every replica.
