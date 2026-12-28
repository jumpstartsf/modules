# Apps on your own machines: Cloudflare Tunnels

Put an app that runs on your own machine, such as a Mac mini, a Linux box or a server
in the office, at `<name>.<your domain>` without opening any inbound ports.
`cloudflared` on the machine dials out to Cloudflare, and requests come back over that
connection.

Use it for:

- internal tools such as Grafana, open only to the teams you choose, with Google
  sign-in and no VPN
- a public app or status page hosted on your own hardware, behind Cloudflare's
  firewall and a rate limit

```
Staff  -> Cloudflare Access (Google groups) -\
                                              >-- Tunnel <prefix>-office <-- cloudflared (replica 1) --> apps on the LAN
Public -> WAF + rate limit -----------------/                           <-- cloudflared (replica 2)
```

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

| Field | Meaning |
| --- | --- |
| `origin` | `http://` or `https://`, a host and a port. With more than one replica, use the LAN address, not `localhost` |
| `exposure` | `internal` (the default) needs sign-in; `external` is public |
| `allow`, `teams` | Who may open an internal app. External apps take neither |
| `enabled: false` | Takes an app down but keeps its config |
| `origin_server_name`, `origin_ca` | For an `https://` origin whose certificate isn't publicly trusted. `origin_ca` is a file name under `/etc/cloudflared/ca/` on every replica |

Defaults are under `golden_paths.tunnel_service`. The plan stops on mistakes such as a
host already in use, or an internal app before Google sign-in is set up in Zero Trust.

## Set up

1. **Config.** Add the tunnel and its services, with `connected: false`, and merge.
   This creates the tunnel, a DNS record per app, and sign-in for internal apps.
2. **Token.** The cloudflare stack's `tunnel_token_steps` output links to the tunnel's
   page in the Cloudflare dashboard. Open it, choose Install connector, and copy the
   token from the command shown.
3. **Each machine.** Copy
   [`tunnels/install-connector.sh`](../tunnels/install-connector.sh) to it, run it as
   an admin user, and paste the token. It installs `cloudflared` as a service that
   starts at boot, and waits until it's connected. Use two machines for a replica pair.
4. **Connected.** Once the tunnel's page shows every replica, set `connected: true` and
   merge. That turns on the health alert.

Jumpstart's express install can do the dashboard steps for you.

## Internal apps

People sign in with Google, and only the roles and teams you list get in. A
[grant](access-requests.md) for a Cloudflare role (`cloudflare shared/<role>`) opens
the apps that role is allowed.

To know who is signed in, your app can read the `Cf-Access-Authenticated-User-Email`
header or, better, verify the `Cf-Access-Jwt-Assertion` token against the audience in
the module's `access_auds` output.

The sign-in cookie is `SameSite=Lax` and `HttpOnly`, on every app behind Access. Other
websites' requests don't carry it, so they can't act as whoever is signed in, and an
internal app can't be shown in a frame on another domain. Scripts in the page can't read
it either.

## External apps

An external app is public, behind Cloudflare's managed firewall rules and a rate limit.
Give it its own sign-in for anything that changes data. Rate limits depend on your
Cloudflare plan:

| Plan | Rules | Period | Block for | Matches |
| --- | --- | --- | --- | --- |
| Free | 1 | 10s | 10s | path only: one rule for the whole domain, with the tightest limit of all external apps. It also counts your sites and internal apps |
| Pro | 2 | 10s, 1m | up to 1h | each app's host |
| Business | 5 | up to 10m | up to 1d | each app's host |

With more external apps than rules, the last rule covers the rest with the tightest
limit among them.

## The Orchard controller

If you run [on-prem runners with Orchard](../runners/onprem/README.md), its controller
is published for you at `orchard.<domain>`, for the ops and admin teams. On each
replica, pass in the controller's certificate:

```sh
./install-connector.sh --ca orchard.crt=/path/to/controller.crt
```

It's at `~/.orchard/controller/controller.crt` on the controller Mac. Ops can then use
`orchard.<domain>` from anywhere, in a browser or with the CLI after
`cloudflared access login orchard.<domain>`. Your runners keep working if the tunnel is
down. Change it with a `services.orchard` entry, or turn it off with `enabled: false`
there.

## Several apps, machines and sites

- One tunnel holds every app on a network. Adding an app is a few lines of config.
- Run the script with the same token on a second machine to make it a replica.
  Cloudflare uses the nearest healthy one and fails over if it drops. Every replica must
  reach every app on the tunnel.
- Machines on different networks get different tunnels, and an app lives on one of them.
- To update `cloudflared`, run `./install-connector.sh --upgrade`, one replica at a time.

## Health

- **Alert.** The ops and admin teams get an email when a connected tunnel is degraded
  or down.
- **On the machine.** Metrics are on `http://127.0.0.1:20241/metrics`, and `/ready` says
  whether it's connected. Logs: `journalctl -u cloudflared-jumpstart` on Linux,
  `/Library/Logs/cloudflared.log` on a Mac.
- **Who signed in.** Zero Trust > Logs > Access.

## Revocation

| What | How |
| --- | --- |
| One person | Remove them from the Google group, or let their grant expire. To end a live session, revoke it in Zero Trust > Users. |
| One app | Delete its service, or set `enabled: false`. |
| A lost or compromised machine | Run `CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=... tunnels/rotate.sh <tunnel ID>`. It disconnects every replica. Then run `install-connector.sh` again on the machines you still trust, with the new token from the dashboard. |
| A whole tunnel | Delete it from `tunnels` with its services. |

## Security

- No inbound ports: `cloudflared` only dials out, on port 7844.
- Treat the tunnel's token like a password: anyone holding it can receive the tunnel's
  traffic. It's never in Terraform, logs or a command line, and only root and the
  service can read it on the machine.
- `cloudflared` runs as its own user, and only the apps you list are reachable.
- TLS checks are never turned off.
- The cloudflare stack's `CLOUDFLARE_API_TOKEN` also needs Account > Cloudflare Tunnel >
  Edit, Account > Notifications > Edit, and Zone > Zone WAF > Edit.
