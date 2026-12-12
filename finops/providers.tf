terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.71.0 added s3_bucket_owner to aws_bcmdataexports_export, which
      # cross-account CUR delivery needs. The other roots stay on ~> 5.0, which
      # is why FinOps is its own root (ADR-0009).
      version = "~> 6.71"
    }
  }

  # Own state key in the dedicated backend (ADR-0003). Persistent: this root is
  # never part of a teardown, so cost history survives every demo destroy.
  backend "s3" {
    bucket       = "jordann6-aws-landing-zone-tfstate"
    key          = "aws-landing-zone/finops.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
    kms_key_id   = "alias/aws-landing-zone-tfstate"
  }
}

# Management account. Only the payer can define an org-wide CUR export, so the
# export itself lives here and delivers into the finops account.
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

# The finops member account: CUR bucket, Athena and the Glue catalog. Billing
# data stays out of management, so analysts never need a management login.
provider "aws" {
  alias  = "finops"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.finops_account_id}:role/${local.member_role_name}"
  }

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

data "terraform_remote_state" "accounts" {
  backend = "s3"
  config = {
    bucket = "jordann6-aws-landing-zone-tfstate"
    key    = "aws-landing-zone/accounts.tfstate"
    region = "us-east-1"
  }
}

data "aws_caller_identity" "management" {}

locals {
  management_account_id = data.aws_caller_identity.management.account_id
  finops_account_id     = data.terraform_remote_state.accounts.outputs.finops_account_id
}
