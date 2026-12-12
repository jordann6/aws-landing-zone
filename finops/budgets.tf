# Budgets by account and by CostCenter, plus the Sandbox budget action (F2b,
# ADR-0009). Budgets are created in management, the only account that sees every
# member's spend. org-monthly-cost and the service anomaly monitor stay in
# terraform/budgets.tf: they are the org ceiling, these are the breakdown.

locals {
  budget_alerts = [
    { type = "FORECASTED", threshold = 100 },
    { type = "ACTUAL", threshold = 100 },
  ]

  sandbox_account_id = data.terraform_remote_state.accounts.outputs.sandbox_account_id
  org_id             = data.terraform_remote_state.accounts.outputs.organization_id
  over_budget_scp_id = data.terraform_remote_state.accounts.outputs.sandbox_over_budget_scp_id
}

# One per vended member account, from the accounts/ vending map, so a new
# account gets a budget with no change here.
resource "aws_budgets_budget" "account" {
  for_each = local.accounts

  name         = "account-${each.key}"
  budget_type  = "COST"
  limit_amount = lookup(var.account_budget_limits, each.key, var.account_budget_default)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name   = "LinkedAccount"
    values = [each.value.id]
  }

  dynamic "notification" {
    for_each = local.budget_alerts
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.type
      subscriber_email_addresses = [var.budget_notification_email]
    }
  }
}

# One per CostCenter value of the cost category, so spend is budgeted by who
# pays for it, tag first and account as the fallback.
resource "aws_budgets_budget" "cost_center" {
  for_each = toset(local.cost_centers)

  name         = "cost-center-${each.value}"
  budget_type  = "COST"
  limit_amount = lookup(var.cost_center_budget_limits, each.value, var.account_budget_default)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # filter_expression (the Expression form) needs metrics set explicitly.
  metrics = ["UnblendedCost"]

  filter_expression {
    cost_categories {
      key           = aws_ce_cost_category.cost_center.name
      values        = [each.value]
      match_options = ["EQUALS"]
    }
  }

  dynamic "notification" {
    for_each = local.budget_alerts
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.type
      subscriber_email_addresses = [var.budget_notification_email]
    }
  }
}

# Spend the cost category could not attribute. Every account is in the
# fallback, so anything here means a gap in the rules, not just a missing tag.
resource "aws_budgets_budget" "unallocated" {
  name         = "cost-center-unallocated"
  budget_type  = "COST"
  limit_amount = var.unallocated_budget_limit
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # filter_expression (the Expression form) needs metrics set explicitly.
  metrics = ["UnblendedCost"]

  filter_expression {
    cost_categories {
      key           = aws_ce_cost_category.cost_center.name
      values        = [aws_ce_cost_category.cost_center.default_value]
      match_options = ["EQUALS"]
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_notification_email]
  }
}

# ---- Sandbox budget action ---------------------------------------------------
#
# At 100% of actual Sandbox spend, AWS Budgets attaches the sandbox-over-budget
# SCP (accounts/policies/sandbox-over-budget.json) to the sandbox account, with
# automatic approval. The SCP denies new spend and leaves teardown allowed
# (SCP-4 proves both in CI). Sandbox only, because it is the one account where
# blocking new resources at the limit is always the right call; in prod the same
# action would be an outage.
#
# Target is the sandbox account, not the Sandbox OU. The OU already carries 4 of
# its 5 SCPs, and ORG-4 cannot see an attachment made by Budgets at runtime, so
# targeting the OU would spend the last slot invisibly and a later fifth SCP
# would make the action fail exactly when it is needed. The account carries only
# FullAWSAccess.

data "aws_iam_policy_document" "budget_action_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.management_account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:budgets::${local.management_account_id}:budget/*"]
    }
  }
}

resource "aws_iam_role" "budget_action" {
  name                 = "lz-budget-sandbox-action"
  description          = "Assumed by AWS Budgets to attach and detach the sandbox-over-budget SCP"
  assume_role_policy   = data.aws_iam_policy_document.budget_action_trust.json
  max_session_duration = 3600
}

# The documented actions for an SCP budget action, scoped to the one policy and
# the one target. It cannot attach any other SCP or touch any other account.
data "aws_iam_policy_document" "budget_action" {
  statement {
    sid     = "AttachOverBudgetScpToSandboxOnly"
    actions = ["organizations:AttachPolicy", "organizations:DetachPolicy"]
    resources = [
      "arn:aws:organizations::${local.management_account_id}:policy/${local.org_id}/service_control_policy/${local.over_budget_scp_id}",
      "arn:aws:organizations::${local.management_account_id}:account/${local.org_id}/${local.sandbox_account_id}",
    ]
  }
}

resource "aws_iam_role_policy" "budget_action" {
  name   = "attach-sandbox-over-budget-scp"
  role   = aws_iam_role.budget_action.id
  policy = data.aws_iam_policy_document.budget_action.json
}

resource "aws_budgets_budget_action" "sandbox_over_budget" {
  budget_name        = aws_budgets_budget.account["sandbox"].name
  action_type        = "APPLY_SCP_POLICY"
  approval_model     = "AUTOMATIC"
  notification_type  = "ACTUAL"
  execution_role_arn = aws_iam_role.budget_action.arn

  action_threshold {
    action_threshold_type  = "PERCENTAGE"
    action_threshold_value = 100
  }

  definition {
    scp_action_definition {
      policy_id  = local.over_budget_scp_id
      target_ids = [local.sandbox_account_id]
    }
  }

  subscriber {
    address           = var.budget_notification_email
    subscription_type = "EMAIL"
  }

  depends_on = [aws_iam_role_policy.budget_action]
}
