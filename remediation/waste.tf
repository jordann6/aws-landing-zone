# Unused-resource finder. A weekly Lambda that reports unattached volumes, idle
# Elastic IPs, old snapshots and long-stopped instances in this account. Report
# only. The role holds Describe calls and a publish permission and nothing that
# changes a resource, so a bug in the code cannot delete anything. It does not use
# the reboot Lambda's cooldown or circuit breaker, because there is no action to
# debounce. Resources tagged CostHygiene=keep are skipped.

resource "aws_cloudwatch_log_group" "waste_finder" {
  #checkov:skip=CKV_AWS_338:30-day retention for a small operational log; a year is a production setting.
  provider = aws.prod

  name              = local.waste_log_group
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.remediation.arn

  tags = { Name = "${local.waste_function}-logs" }
}

data "aws_iam_policy_document" "waste_finder" {
  statement {
    sid = "ReadResourceInventory"
    actions = [
      "ec2:DescribeVolumes",
      "ec2:DescribeAddresses",
      "ec2:DescribeSnapshots",
      "ec2:DescribeImages",
      "ec2:DescribeInstances",
    ]
    #checkov:skip=CKV_AWS_356:Describe calls do not support resource-level permissions.
    resources = ["*"]
  }

  statement {
    sid       = "PublishTheReport"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }

  statement {
    sid       = "UseTheKey"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.remediation.arn]
  }

  statement {
    sid     = "PutMetricsInOneNamespace"
    actions = ["cloudwatch:PutMetricData"]
    #checkov:skip=CKV_AWS_356:PutMetricData does not support resource-level permissions; the namespace condition is the scope.
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["Remediation"]
    }
  }

  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.waste_finder.arn}:*"]
  }
}

resource "aws_iam_role" "waste_finder" {
  provider = aws.prod

  name               = "${local.waste_function}-lambda"
  assume_role_policy = data.aws_iam_policy_document.assume.json

  tags = { Name = "${local.waste_function}-lambda" }
}

resource "aws_iam_role_policy" "waste_finder" {
  provider = aws.prod

  name   = "read-only"
  role   = aws_iam_role.waste_finder.id
  policy = data.aws_iam_policy_document.waste_finder.json
}

data "archive_file" "waste_finder" {
  type        = "zip"
  source_file = "${path.module}/lambda/waste_finder.py"
  output_path = "${path.module}/waste_finder.zip"
}

resource "aws_lambda_function" "waste_finder" {
  #checkov:skip=CKV_AWS_115:The account Lambda concurrency quota is 10, and a reservation would drop unreserved concurrency below the minimum of 10. A weekly report has no concurrency risk.
  #checkov:skip=CKV_AWS_117:The function only calls AWS APIs and holds no data; a VPC adds NAT cost for no isolation gain.
  #checkov:skip=CKV_AWS_116:A failed run re-fires next week and the report is rebuilt from live state; a DLQ adds nothing.
  #checkov:skip=CKV_AWS_272:Code signing adds a signing pipeline for one function in a sandbox-scale account.
  provider = aws.prod

  function_name    = local.waste_function
  role             = aws_iam_role.waste_finder.arn
  runtime          = "python3.13"
  handler          = "waste_finder.lambda_handler"
  filename         = data.archive_file.waste_finder.output_path
  source_code_hash = data.archive_file.waste_finder.output_base64sha256
  timeout          = 120
  memory_size      = 128
  kms_key_arn      = aws_kms_key.remediation.arn

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      SNS_TOPIC_ARN         = aws_sns_topic.alerts.arn
      METRIC_NAMESPACE      = "Remediation"
      VOLUME_MIN_AGE_DAYS   = tostring(var.waste_volume_min_age_days)
      SNAPSHOT_MAX_AGE_DAYS = tostring(var.waste_snapshot_max_age_days)
      STOPPED_MAX_AGE_DAYS  = tostring(var.waste_stopped_max_age_days)
    }
  }

  depends_on = [aws_cloudwatch_log_group.waste_finder, aws_iam_role_policy.waste_finder]

  tags = { Name = local.waste_function }
}

resource "aws_cloudwatch_event_rule" "waste_finder" {
  provider = aws.prod

  name                = "${local.name}-waste-report"
  description         = "Weekly unused-resource report"
  schedule_expression = var.waste_schedule

  tags = { Name = "${local.name}-waste-report" }
}

resource "aws_cloudwatch_event_target" "waste_finder" {
  provider = aws.prod

  rule      = aws_cloudwatch_event_rule.waste_finder.name
  target_id = "waste-finder"
  arn       = aws_lambda_function.waste_finder.arn
}

resource "aws_lambda_permission" "waste_finder" {
  provider = aws.prod

  statement_id  = "AllowWeeklyRule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.waste_finder.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.waste_finder.arn
}
