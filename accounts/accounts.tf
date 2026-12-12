# Member accounts are permanent. They live in this root, which is never part of
# a teardown, so a destroy of the billable layers leaves every account ACTIVE.
#
# close_on_deletion = false: closing an account leaves it SUSPENDED for 90 days,
# still counted against the org account quota and still holding its email alias,
# so a redeploy collides with it. Idle accounts cost nothing.
#
# Retiring an account is therefore a two-step, by hand: move it to the Suspended
# OU (ous.tf), whose deny-all SCP freezes it immediately, then CloseAccount from
# the management account. Its block here is removed only after the 90 days.
# prevent_destroy: with close_on_deletion off, a destroy would try to remove the
# account from the org instead, which fails without standalone billing. Refusing
# the plan up front is the honest behavior.

# Account vending in miniature. Every member account is one entry in this map, so
# a new account is a one-line pull request that plans through the gated
# governance pipeline (apply-governance.yml): the reviewer sees exactly one
# aws_organizations_account to create before approving org-apply. The key is the
# account name and the email alias (org_email_domain with +<key>), so the two can
# never drift apart. See docs/accelerator-vs-bespoke.md for how this maps to
# Control Tower Account Factory / AFT.
#
#   ou       which OU the account lands in
#   gated    created only when full_account_set is true (dev, test, prod, network,
#            shared-services). Where the org is at its account limit, set
#            full_account_set=false to keep only security, log-archive and sandbox.
#   enabled  per-entry switch for accounts that are designed but not deployed
#   env, cc  account-level Environment and CostCenter tags. Spend that cannot be
#            tagged at the resource (support, some data transfer, untaggable
#            services) is attributed through these, and the finops cost category
#            falls back to them. cc-0001 platform, cc-0002 workloads, cc-0003
#            sandbox.
locals {
  accounts = {
    sandbox = { ou = aws_organizations_organizational_unit.sandbox.id, gated = false, enabled = true, env = "sandbox", cc = "cc-0003" }
    dev     = { ou = aws_organizations_organizational_unit.dev.id, gated = true, enabled = true, env = "dev", cc = "cc-0002" }
    test    = { ou = aws_organizations_organizational_unit.test.id, gated = true, enabled = true, env = "test", cc = "cc-0002" }
    prod    = { ou = aws_organizations_organizational_unit.prod.id, gated = true, enabled = true, env = "prod", cc = "cc-0002" }
    # Delegated administrator for the org's detective services (Security Hub,
    # GuardDuty, IAM Access Analyzer), kept apart from the management account.
    security = { ou = aws_organizations_organizational_unit.security.id, gated = false, enabled = true, env = "platform", cc = "cc-0001" }
    # Evidence custody and analysis (ADR-0011). Security detects; forensics holds
    # the encrypted snapshot copies and runs analysis. Kept in the Security OU so
    # the same guardrails apply, and apart from security so a detection-plane
    # compromise cannot reach the evidence.
    forensics = { ou = aws_organizations_organizational_unit.security.id, gated = false, enabled = true, env = "platform", cc = "cc-0001" }
    # Transit Gateway, inspection VPC, Network Firewall, endpoints.
    network = { ou = aws_organizations_organizational_unit.infrastructure.id, gated = true, enabled = true, env = "platform", cc = "cc-0001" }
    # Private DNS resolver, CloudWatch OAM monitoring account, standing controls.
    "shared-services" = { ou = aws_organizations_organizational_unit.infrastructure.id, gated = true, enabled = true, env = "platform", cc = "cc-0001" }
    # Org CloudTrail (Object Lock) and Config delivery; write-only from the rest
    # of the org.
    "log-archive" = { ou = aws_organizations_organizational_unit.infrastructure.id, gated = false, enabled = true, env = "platform", cc = "cc-0001" }
    # Cost and Usage Report 2.0 destination, Athena query layer, and delegated
    # administrator for Cost Optimization Hub and Compute Optimizer. Billing data
    # is kept out of management so analysts never need a management login.
    finops = { ou = aws_organizations_organizational_unit.infrastructure.id, gated = false, enabled = true, env = "platform", cc = "cc-0001" }
    # A dedicated CI/CD account. Designed, not deployed: pipelines run in GitHub
    # Actions over OIDC. The org quota is 20, so vending it needs no raise.
    cicd = { ou = aws_organizations_organizational_unit.deployments.id, gated = true, enabled = var.deployments_account_enabled, env = "platform", cc = "cc-0001" }
  }

  vended_accounts = {
    for name, a in local.accounts : name => a
    if a.enabled && (var.full_account_set || !a.gated)
  }
}

resource "aws_organizations_account" "this" {
  for_each = local.vended_accounts

  name      = each.key
  email     = replace(var.org_email_domain, "@", "+${each.key}@")
  parent_id = each.value.ou

  role_name = "OrganizationAccountAccessRole"

  # Merged over the provider default_tags; Owner stays the default.
  tags = {
    Environment = each.value.env
    CostCenter  = each.value.cc
  }

  close_on_deletion = false

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [role_name]
  }
}
