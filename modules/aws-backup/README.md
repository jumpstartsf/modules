<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->

# aws-backup

Daily and monthly backups, copies in another region or account, and monthly restore tests.

Tested with a simulated cloud. It hasn't run in a real account yet.

## Cost

**$1, plus use** a month.

| What | A month | Price |
| --- | --- | --- |
| Encryption key | $1.00 | $1 a key. One for each vault |
| Backup storage | By use | About $0.10 per GB a month |

What raises it:

- `backup.copy_to_backup_account` (enterprise): about $0.11 per GB a month for RDS copies
- `backup.copy_region`: the storage again, and $0.02 per GB copied
- `backup.restore_testing` (enterprise): $1.50 per restore, and the restored database while it runs

List prices, before tax and credits, checked 2026-12-28. AWS prices are for us-west-2 (Oregon).

## Needs first

- [`aws-postgres`](../aws-postgres/README.md): the databases it backs up
- The growth scale or above, or `backup.plan` on

**`env-vpc` isn't built yet.** Until it is, this module only works with a network of your own.

Only for some settings:

- [`aws-organization`](../aws-organization/README.md): copies to the backup account

In order, with what those need: `aws-bootstrap`, `aws-organization`, `env-vpc`, `aws-postgres`.

Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).
