terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Own state key in the dedicated backend (ADR-0003). Persistent: IPAM holds the
  # address history, so it is never part of the hourly network teardown.
  backend "s3" {
    bucket       = "jordann6-aws-landing-zone-tfstate"
    key          = "aws-landing-zone/ipam.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
    kms_key_id   = "alias/aws-landing-zone-tfstate"
  }
}

# Management account. Only it can register the IPAM delegated administrator.
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "platform"
      Owner       = var.owner
      ManagedBy   = "terraform"
      CostCenter  = var.cost_center
    }
  }
}

# The network account is the delegated administrator and owns IPAM, the pools
# and the RAM shares, beside the Transit Gateway it already runs.
provider "aws" {
  alias  = "network"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.network_account_id}:role/${local.member_role_name}"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "network"
      Owner       = var.owner
      ManagedBy   = "terraform"
      CostCenter  = var.cost_center
    }
  }
}

data "terraform_remote_state" "accounts" {
  backend = "s3"
  config = {
    bucket = "jordann6-aws-landing-zone-tfstate"
    key    = "aws-landing-zone/accounts.tfstate"
    region = "us-east-1"
  }
  lifecycle {
    postcondition {
      condition     = try(self.outputs.ram_organization_sharing_enabled, false)
      error_message = "Apply the persistent accounts RAM-sharing prerequisite before planning IPAM."
    }
    postcondition {
      condition     = try(self.outputs.network_account_id, null) != null
      error_message = "The network account is not vended. Set full_account_set in the accounts root first."
    }
  }
}

locals {
  network_account_id = data.terraform_remote_state.accounts.outputs.network_account_id
  org_arn            = data.terraform_remote_state.accounts.outputs.organization_arn
}
