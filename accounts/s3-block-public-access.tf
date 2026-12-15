# Account-level S3 Block Public Access for every account, set once at the root
# through an S3 policy (ADR-0013). The cloud-security-lab proved that no account
# had the setting, so a public bucket policy succeeded in sandbox. The SCP in
# deny-public-s3.json only stops a principal from changing a setting, so it could
# not create one. This policy turns all four settings on and new accounts inherit it.
resource "aws_organizations_policy" "s3_block_public_access" {
  name        = "block-public-access-all"
  description = "Turns on all four S3 Block Public Access settings in every account"
  type        = "S3_POLICY"
  content     = file("${path.module}/policies/s3-block-public-access.json")
  depends_on  = [aws_organizations_organization.org]
}

resource "aws_organizations_policy_attachment" "s3_block_public_access" {
  policy_id = aws_organizations_policy.s3_block_public_access.id
  target_id = aws_organizations_organization.org.roots[0].id
}
