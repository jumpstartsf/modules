# Apps on your own machines: Cloudflare Tunnels

A service with `type: tunnel` publishes an app that runs on your own
machine (a Mac mini, a Linux box, a server in the office) at
`<name>.<your domain>`, with no inbound ports opened. `cloudflared` on the
machine dials out to Cloudflare; requests come back over that connection.

```
Staff  -> Cloudflare Access (Google groups) -\
                                              >-- Tunnel <prefix>-office <-- cloudflared (replica 1) --> apps on the LAN
Public -> WAF + rate limit -----------------/                           <-- cloudflared (replica 2)
```

Each app is **internal** (the default: behind Cloudflare Access, open to the
Cloudflare roles and teams you name) or **external** (public, behind the WAF
and a rate limit).

## Config

```yaml
tunnels:                        # one per site or LAN: <prefix>-<name> in Cloudflare
  office: { replicas: 2, connected: false }

services:
  grafana:
    type: tunnel
    tunnel: office
    origin: http://10.0.0.20:3000   # as the machines running cloudflared reach it
    host: grafana.acme.com          # default <name>.<domain>
    exposure: internal              # the default
    allow: [admin]                  # Cloudflare roles (default [admin])
    teams: [ops]                    # teams from the access matrix
    session: 8h                     # default 24h
  status:
    type: tunnel
    tunnel: office
    origin: http://10.0.0.21:8080
    exposure: external
    rate_limit: { requests: 50, period: 10s, timeout: 10s }
```

Other fields: `enabled: false` takes an app down but keeps its config;
`origin_server_name` and `origin_ca` check an `https://` origin whose
certificate isn't publicly trusted (`origin_ca` is a file name under
`/etc/cloudflared/ca/` on every replica, put there by `--ca`). TLS
verification is never turned off. Defaults: `golden_paths.tunnel_service`.

The config refuses:

- a tunnel service whose `tunnel` isn't under `tunnels`, or that sets ECS
  fields (`port`, `database`, `scale`, `env_overrides`, ...)
- an `origin` that isn't `http://` or `https://` host and port, or that is
  `localhost` on a tunnel with more than one replica (the other replica
  can't reach it: use the LAN address)
- a `host` outside your domain, or one a site, an Access app, the access
  portal or another service already uses
- an internal app with no Zero Trust sign-in yet (it would be published with
  no login), or with no role or team allowed
- an external app with `allow` or `teams` (it's public), or a rate limit
  your Cloudflare plan doesn't allow

## Set up

1. **Config.** Add the tunnel and its services, with `connected: false`, and
   merge. The cloudflare stack creates the tunnel, its routes, a DNS record
   per app, and an Access app per internal app.
2. **Token.** The stack's `tunnel_token_steps` output links the tunnel's
   page in the Cloudflare dashboard. Open it, choose Install connector, and
   copy the token from the command shown. Terraform never reads the token, so
   it isn't in state or in a pull request's plan.
3. **Each machine** (two for a replica pair): copy `tunnels/install-connector.sh`
   to it and run it as an admin user:
   `./install-connector.sh` then paste the token. It installs `cloudflared`
   from Cloudflare's packages (Homebrew on a Mac), creates a `cloudflared`
   user with no shell, stores the token in `/etc/cloudflared/token` (mode
   0640), installs a systemd or launchd service that restarts on failure and
   at boot, and waits until the connector reaches Cloudflare.
4. **Connected.** Once the tunnel's page shows every replica, set
   `connected: true` and merge. That turns on the health alert.

Express install does the same: Claude drives the setup guide and the
dashboard in your browser, and you run the script in Terminal on each
machine and paste the token yourself.

## Internal apps

Each internal app gets an Access application `cf-shared-<name>-app` and a
policy for the Access groups of its `allow` roles (`cf-shared-<role>`) and
`teams` (`team-<team>`), with Google as the only sign-in. Its tunnel route
also has `cloudflared` check the Access token on the machine, so a request
that somehow skips Access at the edge still doesn't reach the app.

A time-boxed grant for a Cloudflare role (`cloudflare shared/<role>`)
opens the apps that role is allowed, like any other Access app. To know who
is signed in, an app reads `Cf-Access-Authenticated-User-Email`, or better,
verifies the `Cf-Access-Jwt-Assertion` JWT against the audience in the
module's `access_auds` output.

## External apps

An external app is public. The zone already has Bot Fight Mode and
Cloudflare's free managed rules; on Pro and up, cf-account also runs the
Cloudflare Managed Ruleset. Rate limits depend on the plan:

| Plan | Rules | Period | Block for | Matches |
| --- | --- | --- | --- | --- |
| Free | 1 | 10s | 10s | path only: one zone-wide rule with the tightest limit of all external apps, which also counts your sites and internal apps |
| Pro | 2 | 10s, 1m | up to 1h | each app's host |
| Business | 5 | up to 10m | up to 1d | each app's host |

With more external apps than rules, the last rule covers the rest with the
tightest limit among them. Give external apps their own sign-in for
anything that changes data.

## The Orchard controller

With on-prem runners (`ci.runners.package` `github-onprem` or `hybrid`
and `ci.runners.onprem.orchard_url` set), the config adds an internal
service `orchard` at `orchard.<domain>` for the ops and admin teams, on
`ci.runners.onprem.tunnel` (or the only tunnel). Its origin is
`orchard_url`, the controller's LAN address; the bridge and workers keep
using that directly, so runners work even if the tunnel is down. The
controller's certificate is self-signed for the name `orchard-controller`,
so on each replica pass it in:

```sh
./install-connector.sh --ca orchard.crt=/path/to/controller.crt
```

(`~/.orchard/controller/controller.crt` on the controller Mac.) Ops then
use `orchard.<domain>` from anywhere, in a browser or with the CLI after
`cloudflared access login orchard.<domain>`. Change it with a
`services.orchard` entry, or turn it off with `enabled: false` there.

## Several apps, machines and sites

- One tunnel holds every app on a LAN; adding an app is a config line.
- Running the script with the same token on a second machine makes it a
  replica. Cloudflare sends each request to the nearest healthy replica and
  fails over if it drops. Every replica must reach every app on the tunnel.
- Machines on different networks get different tunnels. An app lives on one
  tunnel; failing over between sites needs Cloudflare Load Balancing.
- `./install-connector.sh --upgrade` updates `cloudflared` and restarts it.
  Upgrade replicas one at a time.

## Health

- **Alert.** Connected tunnels email the ops and admin teams' groups when
  Cloudflare marks them degraded or down.
- **On the machine.** Metrics are on `http://127.0.0.1:20241/metrics`
  (`cloudflared_tunnel_ha_connections`, `cloudflared_tunnel_total_requests`,
  `cloudflared_tunnel_request_errors`) and `/ready`. Logs: `journalctl -u
  cloudflared-jumpstart` on Linux, `/Library/Logs/cloudflared.log` on a Mac.
- **Who signed in.** Zero Trust > Logs > Access.

## Revocation

| What | How |
| --- | --- |
| One person | Remove them from the Google group, or let their grant expire. To end a live session, revoke it in Zero Trust > Users. |
| One app | Delete its service, or set `enabled: false`. The apply removes its DNS record, route and Access app. |
| A lost or compromised machine | `CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=... tunnels/rotate.sh <tunnel ID>` sets a new secret and disconnects every replica. Then rerun `install-connector.sh` on the machines you still trust, with the new token from the dashboard. |
| A whole tunnel | Delete it from `tunnels` with its services. |

## Security

- No inbound ports: `cloudflared` only dials out on port 7844 (UDP, then TCP).
- The token is the key to the tunnel: anyone holding it can run a connector
  that receives the tunnel's traffic. It stays out of Terraform state, logs
  and command lines, in a file only root and the service can read.
- `cloudflared` runs as its own user, with a hardened systemd unit on Linux.
  Its routes end in a 404, and private network routing is off.
- On a runner host, the connector runs on the Mac itself, never inside a
  runner VM, so CI jobs can't read its token.
- The cloudflare stack's `CLOUDFLARE_API_TOKEN` needs, on top of what it
  has: Account > Cloudflare Tunnel > Edit, Account > Notifications > Edit,
  and Zone > Zone WAF > Edit.
