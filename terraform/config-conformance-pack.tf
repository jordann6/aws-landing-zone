# Organization conformance pack (S0, ADR-0020). The AWS sample pack "Operational
# Best Practices for CIS AWS Foundations Benchmark Level 1" (v1.4), unmodified,
# deployed to every member account from the security account, the delegated
# administrator for config-multiaccountsetup (accounts/delegated-admins.tf).
#
# Read ADR-0020 before applying. Two things differ from a normal resource.
#
#   1. Recorder scope. The org recorders are deliberately narrow
#      (local.config_recorded_types in config-org.tf), so the change-triggered
#      rules whose resource types are not recorded evaluate nothing. That is
#      expected and is listed in the ADR. The pack is not a substitute for Security
#      Hub's CIS standard, which already scores the zone.
#   2. Deletion. The root deny-disable-detective SCP denies DeleteConformancePack
#      and DeleteConfigRule inside member accounts. Deleting this resource goes
#      through the Config service-linked role, which SCPs do not bind, but a
#      stuck delete is possible, so treat the pack as standing.

resource "aws_config_organization_conformance_pack" "cis_level1" {
  provider = aws.security
  name     = "lz-cis-aws-foundations-l1"

  template_body = file("${path.module}/conformance-packs/cis-aws-foundations-v1.4-level1.yaml")

  # Templated default parameters are kept (90 day key age, 14 character password,
  # and so on), which is what the benchmark specifies.

  depends_on = [aws_config_configuration_aggregator.org]
}
