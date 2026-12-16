# Jumpstart modules

The Terraform modules and client starter behind [Jumpstart](https://github.com/jumpstartsf):
a secure AWS, GitHub, Google Workspace and Cloudflare foundation for a startup,
driven by one `jumpstart.yaml`.

- `modules/`: the modules. `modules/config` reads a client's `jumpstart.yaml`
  over `modules/config/defaults.yaml` and hands every other module its
  settings.
- `starter/`: what a client's code repo gets: `infra/` (the foundation stacks
  and `jumpstart.yaml`), the CI workflows in `.github/`, and repo-root files.
  Jumpstart's setup guide copies it in and fills in the placeholders.
- `tests/`: mocked `terraform test` harnesses wiring the modules the way the
  starter does, against `examples/acme`.
- `runners/onprem/`: the bridge and install scripts for CI runners on a
  client's own machines, through Orchard.
- `tunnels/`: the connector install and rotation scripts for apps on a
  client's own machines, published through Cloudflare Tunnels.
- `docs/`: how client releases, access requests and CI runners work
  (`docs/runners.md`), apps on a client's own machines (`docs/tunnels.md`),
  and how much Jumpstart may reach in a client (`docs/monitoring.md`).

Stacks pin a release:

```hcl
module "config" {
  source      = "git::https://github.com/jumpstartsf/modules.git//modules/config?ref=v1.0.2"
  config_file = "${path.root}/../../jumpstart.yaml"
}
```

Bump `?ref=` to upgrade. CI runs through
[reusable-workflows](https://github.com/jumpstartsf/reusable-workflows).


## License

[Elastic License 2.0](LICENSE). Jumpstart clients, and anyone else, may use,
copy and modify this code, including to run their own infrastructure. You may
not offer it to others as a hosted or managed service, or remove or work
around its license notices.
