# Jumpstart Terraform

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
- `docs/`: how client releases and access requests work.

Stacks pin a release:

```hcl
module "config" {
  source      = "git::https://github.com/jumpstartsf/terraform.git//modules/config?ref=v1.0.0"
  config_file = "${path.root}/../../jumpstart.yaml"
}
```

Bump `?ref=` to upgrade. CI runs through
[reusable-workflows](https://github.com/jumpstartsf/reusable-workflows).
