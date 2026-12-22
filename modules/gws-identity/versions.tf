terraform {
  required_version = ">= 1.10"
  required_providers {
    # The maintained continuation of hashicorp/googleworkspace.
    googleworkspace = {
      source  = "macadmins/googleworkspace"
      version = "~> 1.5"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
