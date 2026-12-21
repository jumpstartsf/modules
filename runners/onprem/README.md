# On-prem runners

GitHub Actions jobs on the client's own machines: a Mac mini or two, or a
mixed rack of Macs and Linux boxes. [Orchard](https://github.com/cirruslabs/orchard)
spreads VMs across the machines (its workers). Each job gets a fresh VM,
Tart on Macs and Vetu on Linux, that runs exactly one job and is then
deleted, so nothing leaks between jobs or repos.

```
GitHub  <-- polls, JIT runner configs --  bridge.py  -- REST -->  Orchard controller
                                                                      |
                                               workers: Mac mini, Mac mini, Linux box
                                                        each runs fresh VMs, one job each
```

Linux jobs on machines with Docker need none of this: see
[runners/docker](../docker/README.md).

`bridge.py` keeps each pool topped up with `idle` booted runners, never more
than `max` VMs. Nothing listens on the internet: the bridge only makes
outbound calls to GitHub and LAN calls to the controller.

## Set up

1. **Config.** In `infra/jumpstart.yaml`, set `ci.runners.package` to
   `github-onprem` or `hybrid` and fill `ci.runners.onprem` (the starter
   file has a commented example): `orchard_url`, the pools, and which job
   classes run on which pool. Classes you don't map stay on GitHub-hosted
   runners.
2. **Runner GitHub App.** Express install offers it when on-prem is on.
   It has one permission, organization self-hosted runners (write). Put its
   app ID and installation ID in the config and keep its private key.
3. **Apply** `infra/foundation/ci-runners`, then save the bridge settings:
   `terraform output -json onprem_bridge > jumpstart-runners.json`.
   Jobs stay on GitHub until step 6.
4. **Controller** (one always-on Mac):
   `./install-controller.sh <controller Mac>.local jumpstart-runners.json runner-app.pem`.
   It installs Orchard, runs the controller and the bridge as launchd
   services, keeps their tokens in the login keychain, and gives the bridge
   a service account with compute rights only. Use the Mac's LAN name
   (System Settings > General > Sharing > Local hostname), the same host as
   `orchard_url`: the bridge and workers reach the controller only on your
   LAN, port 6120. It asks you once to confirm the controller's certificate
   fingerprint, and prints the certificate's path.

   People reach the controller at `orchard.<domain>`, an internal
   Cloudflare Access app for ops and admin that the Cloudflare tunnel stack
   adds when `ci.runners.onprem` is set. The tunnel's origin is the LAN
   address, checked against that certificate. Machines never go through it.
5. **Workers** (every machine, including the controller Mac if it should
   run jobs): on the controller run `orchard get bootstrap-token <name>`,
   then on the machine `./install-worker.sh https://<controller Mac>.local:6120 <token>`.
   Pass labels as a third argument (`size=large`) and target them with a
   pool's `worker_labels`.

6. **Switch jobs over.** Once the org's Settings > Actions > Runners page
   shows an idle `jumpstart-<pool>` runner for each pool, set
   `ci.runners.onprem.connected: true` and merge. The `foundation/github`
   apply then sets `JUMPSTART_RUNNERS_FIRST_TRY` on every private repo, and the
   mapped classes start asking for `jumpstart-<pool>` labels. A job that no
   machine takes within 5 minutes moves to GitHub's runners
   ([how](../../docs/runners.md#when-none-of-your-machines-is-free)).

Check it: `orchard list workers` and `orchard list vms`.

## Pools

| Field | Default | Notes |
| --- | --- | --- |
| `os` | `linux` | `macos` or `linux` |
| `runtime` | `tart` for macos, `vetu` for linux | Linux VMs can also run under Tart on Macs. `docker` pools belong to [runners/docker](../docker/README.md) |
| `image` | required | e.g. `ghcr.io/cirruslabs/macos-runner:sequoia`, `ghcr.io/cirruslabs/ubuntu-runner-arm64:latest` |
| `cpu`, `memory_mb`, `disk_gb` | 4, 8192, 50 | per VM |
| `idle` | 1 | booted runners kept waiting |
| `max` | 2 | VMs at once; macOS allows 2 macOS VMs per Mac |
| `worker_labels` | none | only place VMs on workers with these labels |

The cirruslabs `*-runner` images already include the
GitHub runner; other images download it at boot and check its SHA-256.

## Security

- One job per VM, then the VM is deleted. A VM that never comes online, or
  waits 6 hours for a job, is replaced. One still on a job after 12 hours is
  deleted.
- Public repos never run here: the config leaves these labels out of a
  public repo's variables, so a fork's PR can't run code on your
  machines. Runners also join only the org's default runner group, which
  public repos can't use unless someone allows it. Leave "Allow public
  repositories" off there.
- The bridge holds the runner app's key and an Orchard token limited to
  VMs. The admin token stays in the controller Mac's keychain.
- The single-use runner config sits in the VM's spec on the controller
  until the VM is deleted. Anyone with Orchard compute:read can see it, so
  give that role only to the bridge.

## Caching

Workers keep pulled VM images, so a fresh VM boots in seconds after the
first pull. For dependency caches use `actions/cache` as on GitHub-hosted
runners (it stores in GitHub's cache), or put a pull-through cache on the
LAN and point images at it.

## Limits

- Linux workers with Vetu are less proven than Tart on Macs.
- Cirrus Labs, who made Tart, Vetu and Orchard, joined OpenAI. The tools
  are being relicensed and have no clear maintainer. They run fine today;
  we'll watch for a fork if they stall.
- The bridge polls every 15 seconds, so a job waits up to that long when
  every idle runner is busy. Raise `idle` to avoid it.

Tests: `python3 -m unittest test_bridge.py`.
