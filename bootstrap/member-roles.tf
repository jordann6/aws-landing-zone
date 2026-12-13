# Per-member-account CI roles (ADR-0004). The hourly roots (network, workload,
# delivery) and the governance root (terraform/, which writes into security and
# log-archive) assume into these instead of OrganizationAccountAccessRole when
# they run in CI, so the read-only plan identity stays read-only in every account
# it touches. Local operator runs keep using OrganizationAccountAccessRole.

data "terraform_remote_state" "accounts" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${var.state_key_prefix}/accounts.tfstate"
    region = var.region
  }
}

locals {
  member_accounts = {
    network     = data.terraform_remote_state.accounts.outputs.network_account_id
    prod        = data.terraform_remote_state.accounts.outputs.prod_account_id
    security    = data.terraform_remote_state.accounts.outputs.security_account_id
    log_archive = data.terraform_remote_state.accounts.outputs.log_archive_account_id
    finops      = data.terraform_remote_state.accounts.outputs.finops_account_id
    forensics   = data.terraform_remote_state.accounts.outputs.forensics_account_id
  }
}

module "network_ci_roles" {
  source    = "./modules/member-ci-roles"
  providers = { aws = aws.network }

  plan_principal_arn  = aws_iam_role.gha_plan.arn
  apply_principal_arn = aws_iam_role.gha_apply.arn
}

module "prod_ci_roles" {
  source    = "./modules/member-ci-roles"
  providers = { aws = aws.prod }

  plan_principal_arn  = aws_iam_role.gha_plan.arn
  apply_principal_arn = aws_iam_role.gha_apply.arn
}

module "security_ci_roles" {
  source    = "./modules/member-ci-roles"
  providers = { aws = aws.security }

  plan_principal_arn  = aws_iam_role.gha_plan.arn
  apply_principal_arn = aws_iam_role.gha_apply.arn
}

module "log_archive_ci_roles" {
  source    = "./modules/member-ci-roles"
  providers = { aws = aws.log_archive }

  plan_principal_arn  = aws_iam_role.gha_plan.arn
  apply_principal_arn = aws_iam_role.gha_apply.arn
}

module "finops_ci_roles" {
  source    = "./modules/member-ci-roles"
  providers = { aws = aws.finops }

  plan_principal_arn  = aws_iam_role.gha_plan.arn
  apply_principal_arn = aws_iam_role.gha_apply.arn
}

module "forensics_ci_roles" {
  source    = "./modules/member-ci-roles"
  providers = { aws = aws.forensics }

  plan_principal_arn  = aws_iam_role.gha_plan.arn
  apply_principal_arn = aws_iam_role.gha_apply.arn
}
