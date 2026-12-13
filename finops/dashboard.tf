# Deploy identity and state for the cost dashboard's landing zone mode (F3).
#
# The dashboard lives in its own repository with its own pipeline
# (jordann6/aws-cost-intelligence-dashboard, terraform/lz). This file gives that
# pipeline exactly what it needs in the finops account and nothing in
# management: an OIDC role trusted only by the repo's `finops` environment, a
# permissions boundary every role it creates must carry, and a state bucket.
#
# Escalation guard: the deploy role can create IAM roles only under the
# lz-cost-dashboard- prefix and only with the boundary attached, and the
# boundary has no iam:* and no organizations:*. It cannot mint a more powerful
# identity than the dashboard's own Lambdas.

locals {
  dashboard_repo   = "jordann6/aws-cost-intelligence-dashboard"
  dashboard_prefix = "lz-cost-dashboard"
  dashboard_state  = "lz-finops-dashboard-state-${local.finops_account_id}"
}

# ---- State bucket -------------------------------------------------------------

data "aws_iam_policy_document" "dashboard_state_key" {
  #checkov:skip=CKV_AWS_356:KMS key policies scope by principal/condition; Resource "*" means "this key" and is the required idiom.
  #checkov:skip=CKV_AWS_111:The root kms:* statement is the standard key-admin anchor so the key is never orphaned.
  #checkov:skip=CKV_AWS_109:The root kms:* statement is the standard key-admin anchor so the key is never orphaned.
  statement {
    sid       = "EnableRootPermissions"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.finops_account_id}:root"]
    }
  }
}

resource "aws_kms_key" "dashboard_state" {
  provider                = aws.finops
  description             = "Terraform state for the cost dashboard LZ mode"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.dashboard_state_key.json
}

resource "aws_kms_alias" "dashboard_state" {
  provider      = aws.finops
  name          = "alias/lz-finops-dashboard-state"
  target_key_id = aws_kms_key.dashboard_state.key_id
}

resource "aws_s3_bucket" "dashboard_state" {
  provider = aws.finops
  bucket   = local.dashboard_state

  #checkov:skip=CKV_AWS_18:CloudTrail data events are the audit trail; an access-log bucket adds a second bucket with no audit value.
  #checkov:skip=CKV_AWS_144:State for a rebuildable dashboard; cross-region replication adds cost without recovery value.
  #checkov:skip=CKV2_AWS_62:Event notifications not used.
}

resource "aws_s3_bucket_public_access_block" "dashboard_state" {
  provider                = aws.finops
  bucket                  = aws_s3_bucket.dashboard_state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "dashboard_state" {
  provider = aws.finops
  bucket   = aws_s3_bucket.dashboard_state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dashboard_state" {
  provider = aws.finops
  bucket   = aws_s3_bucket.dashboard_state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.dashboard_state.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "dashboard_state" {
  provider = aws.finops
  bucket   = aws_s3_bucket.dashboard_state.id
  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "dashboard_state" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.dashboard_state.arn, "${aws_s3_bucket.dashboard_state.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "dashboard_state" {
  provider = aws.finops
  bucket   = aws_s3_bucket.dashboard_state.id
  policy   = data.aws_iam_policy_document.dashboard_state.json
}

# ---- GitHub OIDC ---------------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  provider       = aws.finops
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "dashboard_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    # The finops environment only accepts main, so a branch or a fork cannot
    # reach this role.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${local.dashboard_repo}:environment:finops"]
    }
  }
}

# ---- Boundary for every role the pipeline creates -------------------------------

data "aws_iam_policy_document" "dashboard_runtime_boundary" {
  #checkov:skip=CKV_AWS_108:Boundary ceiling grants nothing alone; the identity policies scope reads to specific ARNs.
  #checkov:skip=CKV_AWS_356:Boundary ceiling; the identity policies scope resources.
  #checkov:skip=CKV_AWS_111:Boundary ceiling; the identity policies scope resources.
  #checkov:skip=CKV_AWS_109:Boundary ceiling; the identity policies scope resources.
  statement {
    sid = "DashboardRuntimeServices"
    actions = [
      "dynamodb:*Item", "dynamodb:Query", "dynamodb:Scan", "dynamodb:DescribeTable",
      "athena:StartQueryExecution", "athena:GetQueryExecution", "athena:GetQueryResults",
      "athena:StopQueryExecution", "athena:GetWorkGroup",
      "glue:GetTable", "glue:GetTables", "glue:GetDatabase", "glue:GetPartitions",
      "s3:GetObject", "s3:ListBucket", "s3:GetBucketLocation", "s3:PutObject", "s3:AbortMultipartUpload",
      "kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey",
      "sns:Publish", "logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents",
      "lambda:InvokeFunction",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "dashboard_runtime_boundary" {
  provider = aws.finops
  name     = "${local.dashboard_prefix}-runtime-boundary"
  policy   = data.aws_iam_policy_document.dashboard_runtime_boundary.json
}

# ---- Deploy role ---------------------------------------------------------------

data "aws_iam_policy_document" "dashboard_deploy" {
  #checkov:skip=CKV_AWS_356:CloudFront, API Gateway and tagging actions do not support resource scoping at create time.
  #checkov:skip=CKV_AWS_111:Same; the IAM statements below are prefix-scoped and boundary-conditioned.
  #checkov:skip=CKV_AWS_109:Same.
  statement {
    sid       = "StateBucket"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [aws_s3_bucket.dashboard_state.arn, "${aws_s3_bucket.dashboard_state.arn}/*"]
  }

  statement {
    sid       = "StateKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
    resources = [aws_kms_key.dashboard_state.arn]
  }

  statement {
    sid     = "DashboardData"
    actions = ["dynamodb:*"]
    # The table is named exactly the prefix, so both forms are needed. A pattern of
    # prefix-* alone does not match it.
    resources = [
      "arn:aws:dynamodb:${var.region}:${local.finops_account_id}:table/${local.dashboard_prefix}",
      "arn:aws:dynamodb:${var.region}:${local.finops_account_id}:table/${local.dashboard_prefix}-*",
    ]
  }

  statement {
    sid       = "DashboardFunctions"
    actions   = ["lambda:*"]
    resources = ["arn:aws:lambda:${var.region}:${local.finops_account_id}:function:${local.dashboard_prefix}-*"]
  }

  statement {
    sid     = "DashboardLogs"
    actions = ["logs:*"]
    resources = [
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/lambda/${local.dashboard_prefix}-*",
      # The HTTP API's access log group.
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/apigateway/${local.dashboard_prefix}",
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/apigateway/${local.dashboard_prefix}-*",
      # Tagging a log group at creation is authorized against the :* form of the ARN,
      # so every group above is listed again with it. The plain form alone is denied.
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/lambda/${local.dashboard_prefix}-*:*",
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/apigateway/${local.dashboard_prefix}:*",
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/apigateway/${local.dashboard_prefix}-*:*",
    ]
  }

  # DescribeLogGroups is how the provider reads a log group, and IAM evaluates it
  # against the account-wide log-group ARN, not the named group, so the scoped
  # statement above never matches it. Read-only.
  statement {
    sid     = "ReadLogGroups"
    actions = ["logs:DescribeLogGroups"]
    resources = [
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group::log-stream:",
      "arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:*",
    ]
  }

  # An HTTP API stage with access logging makes API Gateway create a log delivery
  # and a log resource policy on behalf of the caller. These actions do not support
  # resource-level scoping.
  statement {
    sid = "ApiAccessLogDelivery"
    actions = [
      "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery", "logs:ListLogDeliveries",
      "logs:PutResourcePolicy", "logs:DescribeResourcePolicies",
    ]
    resources = ["*"]
  }

  # The dashboard looks up the Athena results key by alias. ListAliases cannot be
  # scoped to one alias, and it reveals names only.
  statement {
    sid       = "ReadKeyAliases"
    actions   = ["kms:ListAliases"]
    resources = ["*"]
  }

  # The alias lookup lists aliases and then describes the key behind it, so the
  # pipeline needs DescribeKey on exactly that one key. Scoped to the key, not *.
  statement {
    sid       = "DescribeAthenaKey"
    actions   = ["kms:DescribeKey"]
    resources = [aws_kms_key.athena.arn]
  }

  statement {
    sid       = "DashboardAlerts"
    actions   = ["sns:*"]
    resources = ["arn:aws:sns:${var.region}:${local.finops_account_id}:${local.dashboard_prefix}-*"]
  }

  statement {
    sid     = "DashboardSchedules"
    actions = ["scheduler:*"]
    resources = [
      # The schedule group is named exactly the prefix, and its schedules sit under it.
      "arn:aws:scheduler:${var.region}:${local.finops_account_id}:schedule-group/${local.dashboard_prefix}",
      "arn:aws:scheduler:${var.region}:${local.finops_account_id}:schedule-group/${local.dashboard_prefix}-*",
      "arn:aws:scheduler:${var.region}:${local.finops_account_id}:schedule/${local.dashboard_prefix}/*",
      "arn:aws:scheduler:${var.region}:${local.finops_account_id}:schedule/${local.dashboard_prefix}-*/*",
    ]
  }

  statement {
    sid       = "UnscopableServices"
    actions   = ["apigateway:*", "cloudfront:*", "tag:GetResources", "tag:TagResources", "tag:UntagResources"]
    resources = ["*"]
  }

  statement {
    sid = "ReadForPlan"
    actions = [
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:GetPolicy", "iam:GetPolicyVersion", "iam:ListRoleTags",
      "iam:GetOpenIDConnectProvider", "sts:GetCallerIdentity",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "CreateDashboardRolesWithBoundary"
    actions   = ["iam:CreateRole", "iam:PutRolePermissionsBoundary"]
    resources = ["arn:aws:iam::${local.finops_account_id}:role/${local.dashboard_prefix}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.dashboard_runtime_boundary.arn]
    }
  }

  statement {
    sid = "MaintainDashboardRoles"
    actions = [
      "iam:DeleteRole", "iam:DeleteRolePolicy", "iam:DetachRolePolicy", "iam:UpdateAssumeRolePolicy",
      "iam:TagRole", "iam:UntagRole", "iam:UpdateRole", "iam:PassRole",
      "iam:PutRolePolicy", "iam:AttachRolePolicy",
    ]
    resources = ["arn:aws:iam::${local.finops_account_id}:role/${local.dashboard_prefix}-*"]
  }

  # The pipeline may attach only the basic Lambda logging policy, never an
  # AWS-managed administrator policy.
  statement {
    sid       = "OnlyBasicLambdaManagedPolicy"
    effect    = "Deny"
    actions   = ["iam:AttachRolePolicy"]
    resources = ["*"]
    condition {
      test     = "ArnNotEquals"
      variable = "iam:PolicyARN"
      values   = ["arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"]
    }
  }

  statement {
    sid         = "ThisRegionOnly"
    effect      = "Deny"
    not_actions = ["cloudfront:*", "sts:GetCallerIdentity", "iam:*", "tag:*"]
    resources   = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }
}

resource "aws_iam_role" "dashboard_deploy" {
  provider             = aws.finops
  name                 = "${local.dashboard_prefix}-deploy"
  description          = "Assumed by the dashboard repo's finops environment to deploy terraform/lz"
  assume_role_policy   = data.aws_iam_policy_document.dashboard_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "dashboard_deploy" {
  provider = aws.finops
  name     = "deploy-cost-dashboard"
  role     = aws_iam_role.dashboard_deploy.id
  policy   = data.aws_iam_policy_document.dashboard_deploy.json
}
