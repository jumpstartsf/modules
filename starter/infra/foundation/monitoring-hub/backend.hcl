# Filled in once bootstrap has created the state bucket.
bucket       = "aws-mgmt-tfstate-<management account id>-s3"
key          = "monitoring-hub/security/terraform.tfstate"
region       = "<state region: client.regions.state, else the primary region>"
use_lockfile = true
encrypt      = true
