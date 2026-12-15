# AWS Health events (S1b, ADR-0025), routed to the existing security-findings topic
# in the security account, which already has a confirmed email subscription.
#
# AWS Health publishes to EventBridge on every support plan, so these rules work
# today for events that affect the security account itself. With organizational
# view enabled (accounts/ var.enable_health_org_view, Business or Enterprise
# support) and the security account as delegated administrator, events for member
# accounts are also delivered to this account's default bus and the same rules
# route them with no change.

locals {
  health_rules = {
    scheduled-change = {
      description = "AWS Health scheduled changes (maintenance, retirements, expiring resources)"
      categories  = ["scheduledChange"]
    }
    account-notification = {
      description = "AWS Health account notifications (security, billing and policy notices)"
      categories  = ["accountNotification"]
    }
    issue = {
      description = "AWS Health issues (service events and degradations)"
      categories  = ["issue"]
    }
  }
}

resource "aws_cloudwatch_event_rule" "health" {
  for_each = local.health_rules
  provider = aws.security

  name        = "aws-health-${each.key}"
  description = each.value.description

  event_pattern = jsonencode({
    source        = ["aws.health"]
    "detail-type" = ["AWS Health Event"]
    detail = {
      eventTypeCategory = each.value.categories
    }
  })
}

resource "aws_cloudwatch_event_target" "health" {
  for_each = local.health_rules
  provider = aws.security

  rule      = aws_cloudwatch_event_rule.health[each.key].name
  target_id = "security-findings"
  arn       = aws_sns_topic.findings.arn

  # A Health event is a large JSON document; send a readable subject-and-body
  # summary to the email subscriber instead.
  input_transformer {
    input_paths = {
      service  = "$.detail.service"
      type     = "$.detail.eventTypeCode"
      category = "$.detail.eventTypeCategory"
      account  = "$.account"
      region   = "$.region"
      start    = "$.detail.startTime"
      desc     = "$.detail.eventDescription[0].latestDescription"
    }
    input_template = "\"AWS Health <category> for <service> (<type>) in account <account>, region <region>, starting <start>. <desc>\""
  }
}
