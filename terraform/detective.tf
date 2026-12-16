# Detective controls, administered from the security account, not the management
# account. Delegating admin keeps day-to-day security operations out of the
# account that can change the org itself.

# --- GuardDuty --------------------------------------------------------------
resource "aws_guardduty_organization_admin_account" "this" {
  admin_account_id = local.security_account_id
}

resource "aws_guardduty_detector" "security" {
  provider = aws.security
  enable   = true
}

# Every current and future member account is enrolled automatically.
resource "aws_guardduty_organization_configuration" "this" {
  provider    = aws.security
  detector_id = aws_guardduty_detector.security.id

  auto_enable_organization_members = "ALL"

  depends_on = [aws_guardduty_organization_admin_account.this]
}

# --- Security Hub with the CIS AWS Foundations Benchmark ---------------------
# Gated by enable_securityhub: set false where Security Hub is already enabled in
# the security account (e.g. a shared account) and managed outside this root.
resource "aws_securityhub_organization_admin_account" "this" {
  count            = var.enable_securityhub ? 1 : 0
  admin_account_id = local.security_account_id
}

resource "aws_securityhub_account" "security" {
  count    = var.enable_securityhub ? 1 : 0
  provider = aws.security

  # CIS 1.4.0 (below) is the scored standard, so the account does not
  # auto-subscribe the defaults. Explicit because the attribute forces
  # replacement, and an imported account reads back false.
  enable_default_standards = false
}

# S1d: central configuration (ADR-0012). In LOCAL mode auto_enable only reaches
# accounts created after it was switched on, so the accounts that already existed
# (eight of ten) were never enrolled and the scored standards covered almost
# nothing. CENTRAL makes one configuration policy, associated with the org root,
# the owner of Security Hub and its standards in every account, current and
# future. Central configuration requires finding aggregation to be on.
resource "aws_securityhub_finding_aggregator" "this" {
  count        = var.enable_securityhub ? 1 : 0
  provider     = aws.security
  linking_mode = "ALL_REGIONS"
  depends_on   = [aws_securityhub_organization_admin_account.this]
}

resource "aws_securityhub_organization_configuration" "this" {
  count       = var.enable_securityhub ? 1 : 0
  provider    = aws.security
  auto_enable = false
  # Must be NONE under CENTRAL; the policy below decides the standards.
  auto_enable_standards = "NONE"

  organization_configuration {
    configuration_type = "CENTRAL"
  }

  depends_on = [
    aws_securityhub_organization_admin_account.this,
    aws_securityhub_account.security,
    aws_securityhub_finding_aggregator.this,
  ]
}

# The one baseline: Security Hub on, CIS 3.0 and FSBP scored, CIS 1.4.0 kept until
# the 3.0 scores are visible and it is retired in its own change.
resource "aws_securityhub_configuration_policy" "baseline" {
  count    = var.enable_securityhub ? 1 : 0
  provider = aws.security
  name     = "lz-baseline"

  configuration_policy {
    service_enabled = true

    # Required whenever service_enabled is true. Config.1 is disabled because the
    # org Config recorders are scoped to six resource types on purpose (cost), so
    # the control can never pass and it pages as CRITICAL in every account. Every
    # other control of the three standards below is evaluated.
    security_controls_configuration {
      disabled_control_identifiers = ["Config.1"]
    }

    enabled_standard_arns = [
      "arn:aws:securityhub:${var.region}::standards/cis-aws-foundations-benchmark/v/3.0.0",
      "arn:aws:securityhub:${var.region}::standards/cis-aws-foundations-benchmark/v/1.4.0",
      "arn:aws:securityhub:${var.region}::standards/aws-foundational-security-best-practices/v/1.0.0",
    ]
  }

  depends_on = [aws_securityhub_organization_configuration.this]
}

data "aws_organizations_organization" "current" {}

# Associated with the root so every account, including ones vended later, is
# governed by the policy with no per-account step.
resource "aws_securityhub_configuration_policy_association" "root" {
  count     = var.enable_securityhub ? 1 : 0
  provider  = aws.security
  target_id = data.aws_organizations_organization.current.roots[0].id
  policy_id = aws_securityhub_configuration_policy.baseline[0].id
}

# The standards were subscribed per account by Terraform before central
# configuration. They stay enabled and are now owned by the policy, so they leave
# state without being destroyed (a destroy would drop the score to nothing).
removed {
  from = aws_securityhub_standards_subscription.cis
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_securityhub_standards_subscription.cis_300
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_securityhub_standards_subscription.fsbp
  lifecycle {
    destroy = false
  }
}

# --- S1: the rest of the detection stack, all administered from security -----
#
# Each service is delegated to the security account with org auto-enable, so a
# new member account is covered on creation. Every one has a switch because they
# bill by volume and the org budget is already tight (docs/finops.md). The
# accounts/ SCP (deny-disable-detective, S0a) makes them impossible to remove
# from a member, the same as Config.

variable "enable_macie" {
  type    = bool
  default = true
}

variable "enable_detective" {
  type    = bool
  default = true
}

variable "enable_inspector" {
  type    = bool
  default = true
}

variable "enable_guardduty_plans" {
  description = "GuardDuty protection plans beyond the foundational CloudTrail/DNS/flow log analysis"
  type        = bool
  default     = true
}

# Access Analyzer: an organization analyzer in security finds resources shared
# outside the org. DenyDisablingAccessAnalyzer already existed with no analyzer
# behind it.
resource "aws_organizations_delegated_administrator" "access_analyzer" {
  account_id        = local.security_account_id
  service_principal = "access-analyzer.amazonaws.com"
}

resource "aws_accessanalyzer_analyzer" "org" {
  provider      = aws.security
  analyzer_name = "lz-org-external-access"
  type          = "ORGANIZATION"
  depends_on    = [aws_organizations_delegated_administrator.access_analyzer]
}

# GuardDuty protection plans. Runtime monitoring agents are left to the EKS and
# EC2 layers that need them; the plans here are agentless.
locals {
  guardduty_features = var.enable_guardduty_plans ? [
    "S3_DATA_EVENTS",
    "EKS_AUDIT_LOGS",
    "EBS_MALWARE_PROTECTION",
    "RDS_LOGIN_EVENTS",
    "LAMBDA_NETWORK_LOGS",
  ] : []
}

resource "aws_guardduty_organization_configuration_feature" "plans" {
  for_each    = toset(local.guardduty_features)
  provider    = aws.security
  detector_id = aws_guardduty_detector.security.id
  name        = each.value
  auto_enable = "ALL"
  depends_on  = [aws_guardduty_organization_configuration.this]

  # AWS attaches sub-settings to some features on its own (RDS_LOGIN_EVENTS gained
  # RDS_DATA_RISK). Declaring none would make every plan strip it and force a
  # destroy and recreate of the feature, so the sub-settings are left to AWS.
  lifecycle {
    ignore_changes = [additional_configuration]
  }
}

# Macie
resource "aws_macie2_organization_admin_account" "this" {
  count            = var.enable_macie ? 1 : 0
  admin_account_id = local.security_account_id
}

# Designating the delegated administrator enables Macie in the security account,
# so there is no separate aws_macie2_account (EnableMacie returns 409 afterwards).
resource "aws_macie2_organization_configuration" "this" {
  count       = var.enable_macie ? 1 : 0
  provider    = aws.security
  auto_enable = true
  depends_on  = [aws_macie2_organization_admin_account.this]
}

# Detective
resource "aws_detective_organization_admin_account" "this" {
  count      = var.enable_detective ? 1 : 0
  account_id = local.security_account_id
}

resource "aws_detective_graph" "security" {
  count      = var.enable_detective ? 1 : 0
  provider   = aws.security
  depends_on = [aws_detective_organization_admin_account.this]
}

resource "aws_detective_organization_configuration" "this" {
  count       = var.enable_detective ? 1 : 0
  provider    = aws.security
  auto_enable = true
  graph_arn   = aws_detective_graph.security[0].graph_arn
}

# Inspector. workload/ecr.tf still enables ECR and EC2 scanning in prod directly;
# remove that enabler in a later workload change, after this applies, so prod is
# never uncovered in between.
resource "aws_inspector2_delegated_admin_account" "this" {
  count      = var.enable_inspector ? 1 : 0
  account_id = local.security_account_id
}

# The delegated administrator account itself must be enabled before it can set
# the org configuration ("Invoking account is not enabled" otherwise).
resource "aws_inspector2_enabler" "security" {
  count          = var.enable_inspector ? 1 : 0
  provider       = aws.security
  account_ids    = [local.security_account_id]
  resource_types = ["EC2", "ECR", "LAMBDA"]
  depends_on     = [aws_inspector2_delegated_admin_account.this]

  timeouts {
    delete = "15m"
  }
}

resource "aws_inspector2_organization_configuration" "this" {
  count    = var.enable_inspector ? 1 : 0
  provider = aws.security
  auto_enable {
    ec2         = true
    ecr         = true
    lambda      = true
    lambda_code = false
  }
  depends_on = [aws_inspector2_enabler.security]
}
