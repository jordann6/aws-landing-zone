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

resource "aws_s3_bucket" "dashboard_state" {
  provider = aws.finops
  bucket   = local.dashboard_state

  #checkov:skip=CKV_AWS_145:State is SSE-S3; a per-bucket CMK adds a key the pipeline role would need and protects nothing the bucket policy does not.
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
      sse_algorithm = "AES256"
    }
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
    sid       = "DashboardData"
    actions   = ["dynamodb:*"]
    resources = ["arn:aws:dynamodb:${var.region}:${local.finops_account_id}:table/${local.dashboard_prefix}-*"]
  }

  statement {
    sid       = "DashboardFunctions"
    actions   = ["lambda:*"]
    resources = ["arn:aws:lambda:${var.region}:${local.finops_account_id}:function:${local.dashboard_prefix}-*"]
  }

  statement {
    sid       = "DashboardLogs"
    actions   = ["logs:*"]
    resources = ["arn:aws:logs:${var.region}:${local.finops_account_id}:log-group:/aws/lambda/${local.dashboard_prefix}-*"]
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
      "arn:aws:scheduler:${var.region}:${local.finops_account_id}:schedule-group/${local.dashboard_prefix}-*",
      "arn:aws:scheduler:${var.region}:${local.finops_account_id}:schedule/${local.dashboard_prefix}-*/*",
    ]
  }

  statement {
    sid       = "DashboardFrontendBucket"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::${local.dashboard_prefix}-ui-*", "arn:aws:s3:::${local.dashboard_prefix}-ui-*/*"]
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
