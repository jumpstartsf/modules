# Same bucket as every stack; this stack's own key.
bucket       = "aws-mgmt-tfstate-<management account id>-s3"
key          = "identity/gws/terraform.tfstate"
region       = "<state region: client.regions.state, else the primary region>"
use_lockfile = true
encrypt      = true
