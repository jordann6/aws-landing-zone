# Cost allocation tags and the CostCenter cost category (F2b, ADR-0009).
#
# Activating a tag key makes it a column in Cost Explorer and CUR. Keys have to
# appear in billing data before they can be activated; all five in the
# dictionary already do, because every root has set them through default_tags.

resource "aws_ce_cost_allocation_tag" "dictionary" {
  for_each = toset(var.cost_allocation_tags)

  tag_key = each.value
  status  = "Active"
}

locals {
  accounts = data.terraform_remote_state.accounts.outputs.account_cost_centers

  # Management is not a vended account, so it is added here. It runs only
  # platform services (org trail, Identity Center, the export), so cc-0001.
  account_cc = merge(
    { for name, a in local.accounts : a.id => a.cost_center },
    { (local.management_account_id) = "cc-0001" },
  )

  cost_centers = sort(distinct(values(local.account_cc)))
}

# One CostCenter view of all spend. Rules are evaluated in order and the first
# match wins:
#
#   1. The resource's own CostCenter tag, for every known cost center.
#   2. Otherwise the account's cost center, from the account tags in the
#      accounts/ vending map.
#   3. Otherwise "unallocated", which has its own tiny budget.
#
# Explicit per-value rules instead of an INHERITED_VALUE rule, because the docs
# do not say whether untagged cost falls through an inherited rule to the next
# one. With regular rules the fallback order is defined, and a tag value outside
# the known set (a typo like cc-001) drops to the account rule instead of
# creating a new cost center.
resource "aws_ce_cost_category" "cost_center" {
  name          = "cost-center"
  rule_version  = "CostCategoryExpression.v1"
  default_value = "unallocated"

  dynamic "rule" {
    for_each = local.cost_centers
    content {
      # AWS returns REGULAR for every non-inherited rule; unset, it plans a
      # perpetual diff (caught by the F2b second plan).
      type  = "REGULAR"
      value = rule.value
      rule {
        tags {
          key           = "CostCenter"
          values        = [rule.value]
          match_options = ["EQUALS"]
        }
      }
    }
  }

  dynamic "rule" {
    for_each = local.cost_centers
    content {
      # AWS returns REGULAR for every non-inherited rule; unset, it plans a
      # perpetual diff (caught by the F2b second plan).
      type  = "REGULAR"
      value = rule.value
      rule {
        dimension {
          key           = "LINKED_ACCOUNT"
          values        = sort([for id, cc in local.account_cc : id if cc == rule.value])
          match_options = ["EQUALS"]
        }
      }
    }
  }

  depends_on = [aws_ce_cost_allocation_tag.dictionary]
}
