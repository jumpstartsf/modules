# Filled in after the first local apply, from the state_bucket output.
bucket       = "aws-mgmt-tfstate-<management account id>-s3"
key          = "bootstrap/mgmt/terraform.tfstate"
region       = "<state region: client.regions.state, else the primary region>"
use_lockfile = true
encrypt      = true
