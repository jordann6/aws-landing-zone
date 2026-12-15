terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Its own state: the Session Manager preferences and their log destinations
  # (near-zero standing cost). Independent of the hourly layers, so the session
  # record survives compute teardowns. Same dedicated backend as every other
  # root (ADR-0003).
  backend "s3" {
    bucket       = "jordann6-aws-landing-zone-tfstate"
    key          = "aws-landing-zone/session-manager.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
    kms_key_id   = "alias/aws-landing-zone-tfstate"
  }
}

data "terraform_remote_state" "accounts" {
  backend = "s3"
  config = {
    bucket = "jordann6-aws-landing-zone-tfstate"
    key    = "aws-landing-zone/accounts.tfstate"
    region = "us-east-1"
  }
}

# Prod account, the only account that runs compute (the compute/ management
# instance and the workload/ EKS nodes). Session Manager preferences are per
# account and region, so this is the only place the document is needed.
provider "aws" {
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${data.terraform_remote_state.accounts.outputs.prod_account_id}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project            = "aws-landing-zone"
      Environment        = "prod"
      Owner              = var.owner
      ManagedBy          = "terraform"
      CostCenter         = var.cost_center
      DataClassification = "confidential"
    }
  }
}
