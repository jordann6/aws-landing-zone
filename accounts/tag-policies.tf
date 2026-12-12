# Organization tag policy. SCPs govern actions; a tag policy governs metadata, so
# spend stays attributable. It defines the tag dictionary (CostCenter, Project,
# Owner, Environment, ManagedBy, the same keys every provider default_tags block
# sets and the platform-guardrails TAG rules require), pins the values
# Environment may take, and enforces the CostCenter and Project keys on the
# resource types most likely to carry cost.
#
# What enforcement does and does not do: AWS rejects a tagging operation that
# sets an enforced key with the wrong capitalization ("project", "costcenter"),
# so a typo cannot split one cost line into two. It does not reject a resource
# created with the key missing. Missing keys are caught at PR time by the OPA
# TAG rules and after the fact by the cost category's account fallback
# (finops/cost-category.tf), which still attributes untagged spend.
#
# Project is the workload tag. DataClassification was dropped (F2b, 2026-12-12):
# no resource set it and no control read it, so it was a key nobody could rely on.
# RDS is absent from enforced_for because tag policies do not support
# enforcement mode for rds:db or rds:cluster.
#
# This is the preventive twin of the FinOps OPA gate: OPA catches it at PR time
# from the HCL, the tag policy catches it at runtime from any path (console, CLI,
# a module the policy could not read statically).
#
# Gated by enable_tag_policy so the governance core can deploy where the tag
# policy document or the TAG_POLICY type still needs work.
resource "aws_organizations_policy" "tag_policy" {
  count       = var.enable_tag_policy ? 1 : 0
  name        = "require-allocation-tags"
  description = "Require and constrain the cost-allocation tags across the org"
  type        = "TAG_POLICY"
  content     = file("${path.module}/policies/tag-policy.json")
}

# Attached at the root so every account inherits it. The management account is
# exempt from SCPs by design but tag policies apply org-wide; that is fine, the
# management account holds no tagged workloads.
resource "aws_organizations_policy_attachment" "root_tag_policy" {
  count     = var.enable_tag_policy ? 1 : 0
  policy_id = aws_organizations_policy.tag_policy[0].id
  target_id = aws_organizations_organization.org.roots[0].id
}
