# Compute Optimizer and Cost Optimization Hub, org-wide, with the finops account
# as delegated administrator for both (F2b, ADR-0009). Each service allows one
# delegated admin per org, registered from management. Trusted access for both
# is enabled in accounts/organization.tf, which applies before this root.
#
# The opt-ins come first so the delegated admin is registered against an
# enrolled org. The registrations live here, next to the opt-ins they depend
# on, rather than in accounts/delegated-admins.tf; S0 consolidates them.

resource "aws_computeoptimizer_enrollment_status" "org" {
  status                  = "Active"
  include_member_accounts = true
}

resource "aws_costoptimizationhub_enrollment_status" "org" {
  include_member_accounts = true
}

resource "aws_organizations_delegated_administrator" "compute_optimizer" {
  account_id        = local.finops_account_id
  service_principal = "compute-optimizer.amazonaws.com"

  depends_on = [aws_computeoptimizer_enrollment_status.org]
}

resource "aws_organizations_delegated_administrator" "cost_optimization_hub" {
  account_id        = local.finops_account_id
  service_principal = "cost-optimization-hub.bcm.amazonaws.com"

  depends_on = [aws_costoptimizationhub_enrollment_status.org]
}
