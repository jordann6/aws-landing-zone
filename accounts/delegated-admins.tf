# Security is the delegated administrator for AWS Config, so the org-wide
# configuration aggregator (terraform/config-aggregator.tf) lives in the security
# account beside GuardDuty and Security Hub, not in the management account.
resource "aws_organizations_delegated_administrator" "config" {
  account_id        = aws_organizations_account.this["security"].id
  service_principal = "config.amazonaws.com"
}

# Organization conformance packs are deployed through this second service
# principal, separate from config.amazonaws.com above. Without it the security
# account cannot call PutOrganizationConformancePack (ADR-0020).
resource "aws_organizations_delegated_administrator" "config_multiaccountsetup" {
  account_id        = aws_organizations_account.this["security"].id
  service_principal = "config-multiaccountsetup.amazonaws.com"
}

# Security is also the delegated administrator for IAM Identity Center, so day to
# day permission set and assignment management happens outside the management
# account (ADR-0019). The instance itself stays in management.
resource "aws_organizations_delegated_administrator" "identity_center" {
  account_id        = aws_organizations_account.this["security"].id
  service_principal = "sso.amazonaws.com"
}
