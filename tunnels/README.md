# Tunnel connectors

Scripts for the machines behind a Cloudflare Tunnel (docs/tunnels.md):

- `install-connector.sh`: runs `cloudflared` as a service on this machine,
  with the token you paste. `--ca <name>=<file>` adds an origin's CA,
  `--upgrade` updates and restarts.
- `rotate.sh <tunnel ID>`: new tunnel secret and every replica disconnected,
  for a lost or compromised machine.
