# Session Manager preferences for the prod account. Every shell session on a
# managed instance is recorded twice, streamed to a CloudWatch log group for
# search and written to a versioned, KMS-encrypted bucket for the long record.
# The compute/ management instance has no SSH key and no inbound path, so
# Session Manager is the only way in, and this is the record of what was done
# there. The same pattern as the other logging in this repo: CMK with rotation,
# public access blocked, TLS only, retention set, standing resources protected
# from destroy.

data "aws_caller_identity" "prod" {}

locals {
  name       = "lz-session-logs"
  account_id = data.aws_caller_identity.prod.account_id
  bucket     = "${local.name}-${local.account_id}-${var.region}"
  log_group  = "/lz/ssm/sessions"
}

# --- CMK -------------------------------------------------------------------------

data "aws_iam_policy_document" "key" {
  #checkov:skip=CKV_AWS_356:KMS key policies scope by principal/condition; Resource "*" means "this key".
  #checkov:skip=CKV_AWS_111:The root kms:* statement is the standard key-admin anchor so the key is never orphaned.
  #checkov:skip=CKV_AWS_109:The service statement is constrained by the log group encryption context.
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

  statement {
    sid       = "AllowLogsForTheSessionLogGroup"
    effect    = "Allow"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.region}.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:${var.region}:${local.account_id}:log-group:${local.log_group}"]
    }
  }
}

resource "aws_kms_key" "sessions" {
  description             = "CMK for Session Manager session logs (bucket and log group)"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.key.json

  # The logs are unreadable without this key, so it is protected too.
  lifecycle {
    prevent_destroy = true
  }

  tags = { Name = "${local.name}-cmk" }
}

resource "aws_kms_alias" "sessions" {
  name          = "alias/${local.name}"
  target_key_id = aws_kms_key.sessions.key_id
}

# --- S3, the long record ---------------------------------------------------------

resource "aws_s3_bucket" "sessions" {
  #checkov:skip=CKV_AWS_18:Access logging on a log bucket is recursive; CloudTrail data events cover object access.
  #checkov:skip=CKV_AWS_144:Cross-region replication is out of scope; the standby design covers the data tier.
  #checkov:skip=CKV2_AWS_62:No consumer needs object event notifications.
  bucket = local.bucket

  # Standing record bucket: terraform destroy fails here on purpose. Remove this
  # block, empty the bucket and destroy deliberately if it is ever retired.
  lifecycle {
    prevent_destroy = true
  }

  tags = { Name = local.bucket }
}

resource "aws_s3_bucket_versioning" "sessions" {
  bucket = aws_s3_bucket.sessions.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "sessions" {
  bucket = aws_s3_bucket.sessions.id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.sessions.arn
    }
  }
}

resource "aws_s3_bucket_public_access_block" "sessions" {
  bucket                  = aws_s3_bucket.sessions.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "sessions" {
  bucket = aws_s3_bucket.sessions.id

  rule {
    id     = "expire-session-logs"
    status = "Enabled"
    filter {}
    expiration {
      days = var.bucket_expiration_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.sessions.arn, "${aws_s3_bucket.sessions.arn}/*"]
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

  # A session log written without the CMK is refused rather than stored under a
  # weaker key.
  statement {
    sid       = "DenyUnencryptedOrWrongKeyPut"
    effect    = "Deny"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.sessions.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "StringNotEqualsIfExists"
      variable = "s3:x-amz-server-side-encryption-aws-kms-key-id"
      values   = [aws_kms_key.sessions.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "sessions" {
  bucket     = aws_s3_bucket.sessions.id
  policy     = data.aws_iam_policy_document.bucket.json
  depends_on = [aws_s3_bucket_public_access_block.sessions]
}

# --- CloudWatch Logs, the searchable window --------------------------------------

resource "aws_cloudwatch_log_group" "sessions" {
  #checkov:skip=CKV_AWS_338:30-day retention for the searchable window; the year-long record is the S3 bucket.
  name              = local.log_group
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.sessions.arn

  tags = { Name = "${local.name}-logs" }
}

# --- instance permissions --------------------------------------------------------
# The agent on the instance writes the logs, so the instance role needs these.
# Attached to the compute/ management role by session_logging_policy_arn.

data "aws_iam_policy_document" "instance" {
  statement {
    sid       = "WriteSessionLogsToS3"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.sessions.arn}/*"]
  }

  # Session Manager checks the bucket encryption before it uploads.
  statement {
    sid       = "ReadBucketEncryption"
    actions   = ["s3:GetEncryptionConfiguration"]
    resources = [aws_s3_bucket.sessions.arn]
  }

  statement {
    sid       = "StreamSessionLogsToCloudWatch"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = ["${aws_cloudwatch_log_group.sessions.arn}:*"]
  }

  statement {
    sid       = "DescribeTheLogGroup"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["arn:aws:logs:${var.region}:${local.account_id}:log-group:*"]
  }

  statement {
    sid       = "UseTheSessionKey"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.sessions.arn]
  }
}

resource "aws_iam_policy" "instance" {
  name        = "prod-${local.name}-write"
  description = "Lets a managed instance write Session Manager logs to the session bucket and log group"
  policy      = data.aws_iam_policy_document.instance.json
}

# --- the preferences document ----------------------------------------------------
# SSM-SessionManagerRunShell is the document the console and the CLI use when no
# document is named, so every interactive session picks these settings up.
# Creating it fails if the document already exists, for example from a console
# save. Import it first (see ADR-0023).

resource "aws_ssm_document" "preferences" {
  name            = "SSM-SessionManagerRunShell"
  document_type   = "Session"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Session Manager preferences for the prod account. Sessions are logged to S3 and CloudWatch Logs under one CMK."
    sessionType   = "Standard_Stream"
    inputs = {
      s3BucketName                = aws_s3_bucket.sessions.id
      s3KeyPrefix                 = "sessions"
      s3EncryptionEnabled         = true
      cloudWatchLogGroupName      = aws_cloudwatch_log_group.sessions.name
      cloudWatchEncryptionEnabled = true
      cloudWatchStreamingEnabled  = true
      kmsKeyId                    = var.encrypt_session_data_with_kms ? aws_kms_key.sessions.arn : ""
      idleSessionTimeout          = tostring(var.idle_session_timeout_minutes)
      maxSessionDuration          = tostring(var.max_session_duration_minutes)
      runAsEnabled                = var.run_as_default_user != ""
      runAsDefaultUser            = var.run_as_default_user
      shellProfile = {
        windows = ""
        linux   = ""
      }
    }
  })

  depends_on = [
    aws_s3_bucket_policy.sessions,
    aws_cloudwatch_log_group.sessions,
  ]
}
