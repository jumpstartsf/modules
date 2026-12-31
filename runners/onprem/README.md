# On-prem runners

Run your GitHub Actions jobs on your own Macs and Linux boxes, each in a fresh virtual machine
that is deleted when the job ends. Use it for macOS and iOS builds, for jobs that need Docker,
or to put hardware you already own to work.

If you only need Linux jobs on machines with Docker, [runners/docker](../docker/README.md) is
simpler.

[Orchard](https://github.com/cirruslabs/orchard) spreads the virtual machines across your
hardware, using Tart on Macs and Vetu on Linux. Jumpstart's bridge keeps a few runners booted and
waiting, and never goes over the limits you set. Nothing listens on the internet.

```
GitHub  <-- outbound only --  bridge  -- your LAN -->  Orchard controller
                                                              |
                                       workers: Mac mini, Mac mini, Linux box
                                                each runs fresh VMs, one job each
```

## Set up

1. **Config.** In `infra/jumpstart.yaml`, set `ci.runners.package` to `github-onprem` or
   `hybrid` and fill in `ci.runners.onprem`: `orchard_url`, the pools, and which
   [job classes](../../docs/runners.md#job-classes) run on which pool. The starter file has a
   commented example. Classes you don't list stay on GitHub's runners.
2. **The controller's key.** On one Mac that is always on, run
   `./install-controller.sh <controller Mac>.local`. It makes the Mac's own key, which stays there, and prints
   a certificate. Set it as `controller_certificate` in the config. With it the Mac adds and removes its own runners through
   [your GitHub access app](../../docs/github-access.md), and nothing else.
3. **Apply** `infra/foundation/github-access`, then `infra/foundation/ci-runners`, and save the bridge's settings:
   `terraform output -json onprem_bridge > jumpstart-runners.json`.
4. **Controller**, on the same Mac:
   `./install-controller.sh <controller Mac>.local jumpstart-runners.json`.
   Use the Mac's name on your network (System Settings > General > Sharing > Local hostname), the
   same as in `orchard_url`. It asks you once to confirm the controller's certificate fingerprint.
5. **Workers**, on every machine that runs jobs, including the controller Mac if you like. On the
   controller, run `orchard get bootstrap-token <name>`. Then on the machine, run
   `./install-worker.sh https://<controller Mac>.local:6120 <token>`. A third argument adds labels
   (`size=large`) that a pool can target with `worker_labels`.
6. **Switch jobs over.** Once your organization's Settings > Actions > Runners page shows an idle
   `jumpstart-<pool>` runner for each pool, set `ci.runners.onprem.connected: true` and merge. A job
   that no machine takes within 5 minutes moves to GitHub's runners
   ([how](../../docs/runners.md#when-none-of-your-machines-is-free)).

Check it with `orchard list workers` and `orchard list vms`. To reach the controller from
elsewhere, see [The Orchard controller](../../docs/tunnels.md#the-orchard-controller).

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

Images that don't include the GitHub runner download it when they start.

## Security

- Each virtual machine runs one job, then is deleted.
- Public repos never run here, so a stranger's pull request can't run code on your machines. Leave
  "Allow public repositories" off on your organization's default runner group.
- The bridge's key can only add and remove its own runners, for your pools' labels. On Orchard it can only
  start and remove virtual machines. The controller's admin token stays in the controller Mac's keychain.
- Jobs can reach your network, as the virtual machines are on it. In Docker they can't.
- Give Orchard's `compute:read` role only to the bridge: it can see runners' single-use settings.

## Caching

Machines keep the VM images they've used, so a fresh one boots in seconds. For dependencies, use
`actions/cache` as on GitHub's runners, or put a cache on your network and point your images at it.

## Limits

- Linux machines with Vetu are less proven than Tart on Macs.
- Tart, Vetu and Orchard come from Cirrus Labs, whose team has joined OpenAI. The tools work today,
  but their future maintenance is unclear.
- When every waiting runner is busy, a job can wait 15 seconds or so for a new one to start booting.
  Raise `idle` to avoid it.
