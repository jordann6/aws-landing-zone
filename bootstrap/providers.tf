terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Separate state key in the same bucket the root module uses. Applied once,
  # locally, with admin credentials, to create the CI identities. After that the
  # credentialed workflows use the roles this module outputs; nothing here is in
  # the hourly-cost path.
  # This root creates the bucket it stores state in (state_backend.tf). The first
  # apply runs against the legacy bucket through a temporary override, then the
  # state moves here (scripts/migrate-state-backend.sh, ADR-0003).
  backend "s3" {
    bucket       = "jordann6-aws-landing-zone-tfstate"
    key          = "aws-landing-zone/bootstrap.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
    kms_key_id   = "alias/aws-landing-zone-tfstate"
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "platform"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}

# Member accounts, for the per-account CI roles (member-roles.tf). bootstrap is
# applied by the operator only, so these use the break-glass org access role.
provider "aws" {
  alias  = "network"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.member_accounts.network}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "network"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}

provider "aws" {
  alias  = "prod"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.member_accounts.prod}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "prod"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}

provider "aws" {
  alias  = "security"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.member_accounts.security}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "security"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}

provider "aws" {
  alias  = "log_archive"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.member_accounts.log_archive}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "log-archive"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}

provider "aws" {
  alias  = "finops"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.member_accounts.finops}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "platform"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}

provider "aws" {
  alias  = "forensics"
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${local.member_accounts.forensics}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = {
      Project     = "aws-landing-zone"
      Environment = "platform"
      Owner       = "jordan"
      ManagedBy   = "terraform"
      CostCenter  = "cc-0001"
    }
  }
}
