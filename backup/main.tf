# The standard backup vault and role in the prod account. The organization backup
# policy (accounts/backup-policy.tf) creates the backup plan in each target account
# and points it at a vault and role of a fixed name, so both must exist here first.
# This root is small and independent of the hourly layers, so it survives teardowns.
#
# The vault is locked. Until lock_changeable_days passes the lock can still be
# removed. After that it is compliance mode: nobody, including the account root, can
# delete a recovery point early or delete a vault that still holds one. That is the
# ransomware property, and also the reason to finish any demo inside the window.

data "aws_caller_identity" "prod" {
  provider = aws.prod
}

locals {
  account_id = data.aws_caller_identity.prod.account_id
  vault_name = "lz-org-backup"
  role_name  = "lz-org-backup"
}

data "aws_iam_policy_document" "key" {
  #checkov:skip=CKV_AWS_356:KMS key policies scope by principal; Resource "*" means "this key".
  #checkov:skip=CKV_AWS_111:The root kms:* statement is the standard key-admin anchor so the key is never orphaned.
  #checkov:skip=CKV_AWS_109:The root kms:* statement is the standard key-admin anchor so the key is never orphaned.
  statement {
    sid       = "EnableRootPermissions"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }
}

resource "aws_kms_key" "vault" {
  provider = aws.prod

  description             = "CMK for the ${local.vault_name} backup vault"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.key.json

  tags = { Name = "${local.vault_name}-cmk" }
}

resource "aws_kms_alias" "vault" {
  provider = aws.prod

  name          = "alias/${local.vault_name}"
  target_key_id = aws_kms_key.vault.key_id
}

resource "aws_backup_vault" "this" {
  provider = aws.prod

  name        = local.vault_name
  kms_key_arn = aws_kms_key.vault.arn

  tags = { Name = local.vault_name }
}

resource "aws_backup_vault_lock_configuration" "this" {
  provider = aws.prod

  backup_vault_name   = aws_backup_vault.this.name
  min_retention_days  = var.min_retention_days
  max_retention_days  = var.max_retention_days
  changeable_for_days = var.lock_changeable_days
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "backup" {
  provider = aws.prod

  name               = local.role_name
  assume_role_policy = data.aws_iam_policy_document.assume.json

  tags = { Name = local.role_name }
}

resource "aws_iam_role_policy_attachment" "backup" {
  provider = aws.prod

  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_iam_role_policy_attachment" "restore" {
  provider = aws.prod

  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores"
}
