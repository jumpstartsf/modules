# Jumpstart modules

The Terraform modules and client starter behind [Jumpstart](https://github.com/jumpstartsf):
a secure AWS, GitHub, Google Workspace and Cloudflare foundation for a startup,
driven by one `jumpstart.yaml`.

- `modules/`: the modules. `modules/config` reads a client's `jumpstart.yaml`
  over `modules/config/defaults.yaml` and hands every other module its
  settings.
- `starter/`: what a client's code repo gets: `infra/` (the foundation stacks
  and `jumpstart.yaml`), the CI workflows in `.github/`, the dev container in
  `.devcontainer/`, a sample service per language, and repo-root files.
  Jumpstart's setup guide copies it in and fills in the placeholders.
- `tests/`: mocked `terraform test` harnesses wiring the modules the way the
  starter does, against `examples/acme`. A module with rules of its own to
  check has a `tests/` folder beside it.
- `runners/onprem/`: the bridge and install scripts for CI runners on a
  client's own machines, through Orchard.
- `runners/docker/`: the same bridge for Windows, Mac and Linux machines with
  Docker: the controller's and the jobs' images.
- `images/dev/`: the public images a client's dev container starts from: a
  small base, and Node, Python, Go and Rust on top.
- `tunnels/`: the connector install and rotation scripts for apps on a
  client's own machines, published through Cloudflare Tunnels.
- `docs/`: how an engineer's first day works (`docs/dev-setup.md`), how client releases, access requests and CI runners work
  (`docs/runners.md`), apps on a client's own machines (`docs/tunnels.md`),
  each engineer's sandbox account, budget and cleanup (`docs/sandbox.md`), how much
  Jumpstart may reach in a client (`docs/monitoring.md`), and the SIEM add-on
  (`docs/siem.md`).

Stacks follow the major release:

```hcl
module "config" {
  source      = "git::https://github.com/jumpstartsf/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}
```

Every merge to `main` that passes CI is released automatically
(`.github/workflows/release.yml`): a `vX.Y.Z` tag, a GitHub release, and
`v1` moved to it, so stacks on `?ref=v1` get it on their next plan with
nothing to bump. Title a PR `feat: ...` for a minor release; `feat!: ...`
or a `BREAKING CHANGE:` line starts `v2`, which stacks move to by PR.
To hold a stack still, pin a release tag (`?ref=v1.3.0`) instead. CI runs through
[reusable-workflows](https://github.com/jumpstartsf/reusable-workflows).


## License

[Elastic License 2.0](LICENSE). Jumpstart clients, and anyone else, may use,
copy and modify this code, including to run their own infrastructure. You may
not offer it to others as a hosted or managed service, or remove or work
around its license notices.
