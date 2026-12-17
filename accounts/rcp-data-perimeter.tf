# Identity perimeter for S3 as an organization Resource Control Policy (ADR-0016).
# Every request to a bucket or object in a member account must come from a principal
# in this organization or from an AWS service principal. A bucket policy or ACL that
# grants an outside account therefore stops working, even if someone writes one.
#
# RCPs do not apply to resources in the management account, only to members.
# Exceptions are documented in the ADR. The one escape hatch is a resource tag,
# dp:exclude:identity = true, which exempts a single bucket.
#
# Blast radius is every S3 request in every member account. Plan and review only,
# nothing here has been applied. To stage the rollout, set rcp_data_perimeter_targets
# to the Sandbox OU id first.
variable "rcp_data_perimeter_targets" {
  description = "Policy targets for the S3 identity perimeter RCP. Empty means the organization root."
  type        = list(string)
  default     = []
}

resource "aws_organizations_policy" "rcp_identity_perimeter" {
  name        = "rcp-s3-identity-perimeter"
  description = "Deny S3 access from principals outside the organization, AWS services excepted"
  type        = "RESOURCE_CONTROL_POLICY"
  content = templatefile("${path.module}/policies/rcp-identity-perimeter.json.tftpl", {
    org_id = aws_organizations_organization.org.id
  })
  depends_on = [aws_organizations_organization.org]
}

resource "aws_organizations_policy_attachment" "rcp_identity_perimeter" {
  for_each = toset(length(var.rcp_data_perimeter_targets) == 0 ? [aws_organizations_organization.org.roots[0].id] : var.rcp_data_perimeter_targets)

  policy_id = aws_organizations_policy.rcp_identity_perimeter.id
  target_id = each.value
}
