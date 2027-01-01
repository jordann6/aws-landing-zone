# Security is the delegated administrator for AWS Config, so the org-wide
# configuration aggregator (terraform/config-aggregator.tf) lives in the security
# account beside GuardDuty and Security Hub, not in the management account.
resource "aws_organizations_delegated_administrator" "config" {
  account_id        = aws_organizations_account.this["security"].id
  service_principal = "config.amazonaws.com"
}

# S1b: AWS Health organizational view is administered from the security account,
# so org-wide scheduled changes and account notifications can be read there. Gated
# with the trusted access in organization.tf; see ADR-0025.
resource "aws_organizations_delegated_administrator" "health" {
  count = var.enable_health_org_view ? 1 : 0

  account_id        = aws_organizations_account.this["security"].id
  service_principal = "health.amazonaws.com"

  depends_on = [aws_organizations_organization.org]
}

# Security is also the delegated administrator for IAM Identity Center, so day to
# day permission set and assignment management happens outside the management
# account (ADR-0019). The instance itself stays in management.
resource "aws_organizations_delegated_administrator" "identity_center" {
  account_id        = aws_organizations_account.this["security"].id
  service_principal = "sso.amazonaws.com"
}
