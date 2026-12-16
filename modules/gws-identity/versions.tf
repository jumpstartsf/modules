terraform {
  required_version = ">= 1.10"
  required_providers {
    # hashicorp/googleworkspace was archived in 2025; this is its maintained
    # continuation with the same resources. See the iac-devops lessons log.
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
