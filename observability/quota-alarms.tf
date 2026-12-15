# Service quota alarms (ADR-0024). The AWS/Usage namespace publishes in-use counts
# for a small set of quotas, and CloudWatch can read the quota itself with the
# SERVICE_QUOTA() metric math function, so one alarm can watch usage as a percent
# of the limit. The alarms live in the prod account, where the metric is
# published, and notify the security-findings topic, whose email subscription is
# confirmed. They notify on ALARM only, this is a heads-up, not an incident.
#
# Only quotas that AWS/Usage publishes can be alarmed this way. VPCs, Elastic IPs,
# NAT gateways, IAM roles and SCPs per organization are not published, so they are
# covered by the scheduled check described in ADR-0024, not by this file.

locals {
  quota_alarm_threshold_percent = var.quota_alarm_threshold_percent

  quota_alarms = {
    quota-ec2-ondemand-standard-vcpu = {
      description = "Prod running On-Demand Standard EC2 vCPUs above ${var.quota_alarm_threshold_percent} percent of the quota"
      dimensions = {
        Service  = "EC2"
        Resource = "vCPU"
        Type     = "Resource"
        Class    = "Standard/OnDemand"
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "quota" {
  for_each = local.quota_alarms
  provider = aws.prod

  alarm_name          = each.key
  alarm_description   = each.value.description
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.quota_alarm_threshold_percent
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.findings.arn]

  metric_query {
    id          = "utilization"
    expression  = "100 * usage / SERVICE_QUOTA(usage)"
    label       = "Percent of quota in use"
    return_data = true
  }

  metric_query {
    id = "usage"

    metric {
      namespace   = "AWS/Usage"
      metric_name = "ResourceCount"
      dimensions  = each.value.dimensions
      stat        = "Maximum"
      period      = 300
    }
  }

  depends_on = [aws_sns_topic_policy.findings]
}
