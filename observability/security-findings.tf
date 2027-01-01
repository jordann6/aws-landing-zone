# Finding routing, in the security account. GuardDuty and Security Hub are both
# administered from here, so findings from every member account land on this
# account's default event bus. HIGH and CRITICAL findings go to one topic, which
# the forensics runbook (aws-incident-forensics, security account) and an
# optional email subscribe to.

data "aws_iam_policy_document" "findings_key" {
  #checkov:skip=CKV_AWS_356:KMS key policies scope by principal/condition; Resource "*" means "this key" and is the required idiom.
  #checkov:skip=CKV_AWS_111:The root kms:* statement is the standard key-admin anchor so the key is never orphaned.
  #checkov:skip=CKV_AWS_109:The service statement is constrained by the SNS topic encryption context.
  statement {
    sid       = "EnableRootPermissions"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.security_account_id}:root"]
    }
  }

  # EventBridge cannot publish to a topic under the AWS-managed aws/sns key, so
  # the topic gets this key and EventBridge gets use of it for this topic only.
  statement {
    sid       = "AllowEventBridgeForFindingsTopic"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey*", "kms:Decrypt"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:EncryptionContext:aws:sns:topicArn"
      values   = ["arn:aws:sns:${var.region}:${local.security_account_id}:security-findings"]
    }
  }

  # ADR-0024: the quota alarms in the prod account publish here, and CloudWatch
  # needs use of the key to do it, for this topic only.
  statement {
    sid       = "AllowCloudWatchForFindingsTopic"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey*", "kms:Decrypt"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:EncryptionContext:aws:sns:topicArn"
      values   = ["arn:aws:sns:${var.region}:${local.security_account_id}:security-findings"]
    }
  }
}

resource "aws_kms_key" "findings" {
  provider = aws.security

  description             = "CMK for the security-findings topic"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.findings_key.json

  tags = { Name = "security-findings-cmk" }
}

resource "aws_kms_alias" "findings" {
  provider = aws.security

  name          = "alias/security-findings-cmk"
  target_key_id = aws_kms_key.findings.key_id
}

resource "aws_sns_topic" "findings" {
  provider = aws.security

  name              = "security-findings"
  kms_master_key_id = aws_kms_key.findings.arn
}

data "aws_iam_policy_document" "findings_topic" {
  # ADR-0011: the forensics runbook runs in the forensics account and subscribes
  # its starter function here. Subscribe only, inside this organization.
  statement {
    sid       = "AllowForensicsSubscribe"
    effect    = "Allow"
    actions   = ["sns:Subscribe", "sns:Receive"]
    resources = [aws_sns_topic.findings.arn]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.acct.forensics_account_id}:root"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [local.acct.organization_id]
    }
  }

  # ADR-0024: quota alarms in the prod account publish here.
  statement {
    sid       = "AllowQuotaAlarmsPublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.findings.arn]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.prod_account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:cloudwatch:${var.region}:${local.prod_account_id}:alarm:quota-*"]
    }
  }

  statement {
    sid       = "AllowFindingRulesPublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.findings.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values = concat(
        [
          aws_cloudwatch_event_rule.guardduty_high.arn,
          aws_cloudwatch_event_rule.securityhub_high.arn,
        ],
        aws_cloudwatch_event_rule.forensics_drill[*].arn,
      )
    }
  }
}

resource "aws_sns_topic_policy" "findings" {
  provider = aws.security

  arn    = aws_sns_topic.findings.arn
  policy = data.aws_iam_policy_document.findings_topic.json
}

resource "aws_sns_topic_subscription" "findings_email" {
  count    = var.alert_email == null ? 0 : 1
  provider = aws.security

  topic_arn = aws_sns_topic.findings.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# GuardDuty severity is numeric: 7.0 to 8.9 is HIGH, 9.0 and up is CRITICAL.
resource "aws_cloudwatch_event_rule" "guardduty_high" {
  provider = aws.security

  name        = "guardduty-high-critical"
  description = "GuardDuty findings at HIGH or CRITICAL severity, org-wide"

  event_pattern = jsonencode({
    source        = ["aws.guardduty"]
    "detail-type" = ["GuardDuty Finding"]
    detail = {
      severity = [{ numeric = [">=", 7] }]
    }
  })
}

# Security Hub re-imports GuardDuty findings, so GuardDuty is excluded here to
# avoid paging twice for one event. Security Hub's own control findings are
# excluded too. They are compliance posture, not detections, and each periodic
# re-check re-imports the same unchanged failing finding, so every cycle sent
# another email (about 1,700 in 30 hours on 2026-12-15). Posture stays visible
# in the console and the score. Inspector, Macie and other product findings
# still route.
resource "aws_cloudwatch_event_rule" "securityhub_high" {
  provider = aws.security

  name        = "securityhub-high-critical"
  description = "Product findings at HIGH or CRITICAL severity from Security Hub, excluding GuardDuty duplicates and Security Hub control (posture) findings"

  event_pattern = jsonencode({
    source        = ["aws.securityhub"]
    "detail-type" = ["Security Hub Findings - Imported"]
    detail = {
      findings = {
        Severity    = { Label = ["HIGH", "CRITICAL"] }
        Workflow    = { Status = ["NEW"] }
        RecordState = ["ACTIVE"]
        ProductName = [{ "anything-but" = ["GuardDuty", "Security Hub"] }]
      }
    }
  })
}

resource "aws_cloudwatch_event_target" "guardduty_high" {
  provider = aws.security

  rule      = aws_cloudwatch_event_rule.guardduty_high.name
  target_id = "security-findings"
  arn       = aws_sns_topic.findings.arn
}

resource "aws_cloudwatch_event_target" "securityhub_high" {
  provider = aws.security

  rule      = aws_cloudwatch_event_rule.securityhub_high.name
  target_id = "security-findings"
  arn       = aws_sns_topic.findings.arn
}

# Forensics drill, off by default. GuardDuty sample findings name a fictitious
# instance, so they prove routing but cannot drive containment of a real host.
# A drill event is GuardDuty-shaped (same detail as a real finding) and names a
# real instance; it can only be sent from inside the security account, and the
# rule exists only while enable_forensics_drill is true for a proof session.
resource "aws_cloudwatch_event_rule" "forensics_drill" {
  count    = var.enable_forensics_drill ? 1 : 0
  provider = aws.security

  name        = "forensics-drill"
  description = "GuardDuty-shaped drill findings for the forensics runbook proof"

  event_pattern = jsonencode({
    source        = ["lz.forensics.drill"]
    "detail-type" = ["GuardDuty Finding"]
    detail = {
      severity = [{ numeric = [">=", 7] }]
    }
  })
}

resource "aws_cloudwatch_event_target" "forensics_drill" {
  count    = var.enable_forensics_drill ? 1 : 0
  provider = aws.security

  rule      = aws_cloudwatch_event_rule.forensics_drill[0].name
  target_id = "security-findings"
  arn       = aws_sns_topic.findings.arn
}
