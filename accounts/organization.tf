resource "aws_organizations_organization" "org" {
  aws_service_access_principals = [
    "cloudtrail.amazonaws.com",
    "config.amazonaws.com",
    "config-multiaccountsetup.amazonaws.com",
    "guardduty.amazonaws.com",
    "securityhub.amazonaws.com",
    "access-analyzer.amazonaws.com",
    "ram.amazonaws.com",
    "sso.amazonaws.com",
    "ec2.amazonaws.com",
    # Step 5: Firewall Manager (security is its admin) and service-managed
    # StackSets (member Config recorders). StackSets access was activated with
    # `aws cloudformation activate-organizations-access`, which also creates the
    # AWSServiceRoleForCloudFormationStackSetsOrgAdmin role; listing it here
    # keeps that setting from reading as drift.
    "fms.amazonaws.com",
    "member.org.stacksets.cloudformation.amazonaws.com",
    # F2b: Compute Optimizer and Cost Optimization Hub, both delegated to the
    # finops account (finops/optimization.tf). Enabling trusted access here,
    # before the finops root opts the org in, keeps the opt-in from showing up
    # as drift in this list.
    "compute-optimizer.amazonaws.com",
    "cost-optimization-hub.bcm.amazonaws.com",
    # S0: trusted access for the detection services S1 delegates to security.
    "macie.amazonaws.com",
    "detective.amazonaws.com",
    "inspector2.amazonaws.com",
    # GuardDuty EBS malware protection needs its own trusted access.
    "malware-protection.guardduty.amazonaws.com",
    # F4: organization backup policies need trusted access for AWS Backup.
    "backup.amazonaws.com",
    # S1b: VPC IPAM. The network account is the delegated administrator, set in
    # ipam/. The EnableIpamOrganizationAdminAccount call would turn this on by
    # itself, so it is listed here to keep that from reading as drift.
    "ipam.amazonaws.com",
  ]

  enabled_policy_types = [
    "SERVICE_CONTROL_POLICY",
    "TAG_POLICY",
    "DECLARATIVE_POLICY_EC2",
    "S3_POLICY",
    "BACKUP_POLICY",
  ]

  feature_set = "ALL"

  # The org outlives every teardown; see accounts.tf.
  lifecycle {
    prevent_destroy = true
  }
}
