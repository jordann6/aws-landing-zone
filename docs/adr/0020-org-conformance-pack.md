# ADR-0020: Organization conformance pack from the delegated Config administrator

- **Status:** proposed (S0, not applied)
- **Date:** 2026-12-15

## Context

Security Hub scores the CIS standard from Config's recorded state, but nothing in the
organization evaluates a named benchmark as Config rules in every member account.
An organization conformance pack does that from one place. Two constraints shape it.

- The org recorders are deliberately narrow (`config_recorded_types` in
  `terraform/config-org.tf`, six resource types) to keep standing cost near zero.
  Change-triggered rules on any other resource type have nothing to evaluate.
- The root SCP `deny-disable-detective` denies `DeleteConformancePack` and
  `DeleteConfigRule` in member accounts, so a lab cannot remove a pack from inside
  an account. See the note on deletion below.

## Decision

- **Pack.** The AWS sample pack "Operational Best Practices for CIS AWS Foundations
  Benchmark Level 1" (v1.4), 44 rules, kept verbatim in
  `terraform/conformance-packs/cis-aws-foundations-v1.4-level1.yaml` so it can be diffed
  against upstream. Level 1 was chosen over Level 2 because the larger pack adds rules
  for resource types the recorders do not capture. The file is 21 KB, under the 51,200
  byte template limit.
- **Deployed from the security account**, the Config delegated administrator, with
  `aws_config_organization_conformance_pack` in `terraform/config-conformance-pack.tf`.
  Organization packs need a second delegation, for `config-multiaccountsetup.amazonaws.com`,
  added in `accounts/delegated-admins.tf`. That root applies first.
- **Recorders are not widened.** Widening is a separate cost decision.
- **Scoring, not enforcing.** Like the Azure HIPAA initiative, the pack reports
  compliance. Remediation stays with the existing SCPs and the remediation roles.

## What the recorders mean for the pack

Recorded types are `EC2::SecurityGroup`, `EC2::Instance`, `ElasticLoadBalancingV2::LoadBalancer`,
`WAFv2::WebACL`, `S3::Bucket` and `Logs::LogGroup`. IAM types are global and
`include_global_resource_types` is false. Classification below comes from AWS's rule
documentation and the pack template. It has not been checked against a live
deployment, so confirm each group after the first apply.

**26 automated rules and 18 process-check rules.**

Evaluable on recorded types (7). Expect real results.
`restricted-ssh`, `restricted-common-ports`, `s3-bucket-level-public-access-prohibited`,
`s3-bucket-logging-enabled`, `s3-bucket-public-read-prohibited`,
`s3-bucket-public-write-prohibited`, `s3-bucket-versioning-enabled`.
Likely NON_COMPLIANT in places: `s3-bucket-logging-enabled` (the log buckets skip access
logging on purpose) and `s3-bucket-versioning-enabled` on any bucket without versioning.

Change-triggered on a type that is not recorded (8). These report no resources in
scope, shown as INSUFFICIENT_DATA or an empty result, never COMPLIANT.
`encrypted-volumes` (EC2::Volume), `iam-no-inline-policy-check`,
`iam-policy-no-statements-with-admin-access`, `iam-user-group-membership-check`,
`iam-user-no-policies-check` (IAM types), `nacl-no-unrestricted-ssh-rdp`
(EC2::NetworkAcl), `rds-snapshot-encrypted`, `rds-storage-encrypted` (RDS types, none
deployed). Recording them would turn them on. Volumes and network ACLs are the
useful two, at a few extra configuration items per account.

Periodic, account-level rules that do not depend on the recorders (11). They evaluate,
and several are likely NON_COMPLIANT in member accounts today.
`root-account-mfa-enabled` (member root users have no MFA until centralized root
access removes them, an S0 item), `iam-password-policy` (no member account sets one),
`ec2-ebs-encryption-by-default`, `cloud-trail-cloud-watch-logs-enabled`,
`multi-region-cloudtrail-enabled`, `access-keys-rotated`, `iam-user-unused-credentials-check`,
`mfa-enabled-for-iam-console-access`, `iam-root-access-key-check`, `iam-policy-in-use`,
and `s3-account-level-public-access-blocks-periodic`, which should be COMPLIANT
after ADR-0013.

Process checks (18), source `AWS_CONFIG_PROCESS_CHECK` (account contacts, security
questions, root account use, the CloudWatch metric filter alarms, Access Analyzer and
others). These are manual attestations and have no automatic evaluation, so they will
not report compliance. Several overlap controls already proven elsewhere (the
Access Analyzer and CloudTrail alarm items). They are kept so the pack stays diffable.

## Cost estimate

Config charges $0.001 per conformance pack evaluation for the first 100,000 in a
month and region, then less. Rules with no resources in scope and process checks
evaluate nothing. Assumptions, 11 active accounts, one region.

- Periodic rules, 11 rules x 11 accounts x 30 daily runs, about 3,600 evaluations.
  IAM-user rules add one per user per run, a handful.
- Change-triggered rules, 7 rules on security groups and buckets. The first pass is
  resources x rules, a few hundred, then churn. The hourly stack creates and destroys
  security groups, adding a few hundred more in a month it runs.

Expected about 4,000 to 6,000 evaluations, so roughly **$4 to $6 a month**, with $10 as
a ceiling if recording widens or the hourly stack runs often. Configuration item cost
does not change. This is an estimate from public pricing, not a measured number.

## Consequences

- Apply order. `accounts/` first (delegation), then `terraform/`. `terraform plan` in
  each shows exactly one resource to add and nothing else.
- Expect a first-day sea of NON_COMPLIANT and INSUFFICIENT_DATA rows. That is a
  baseline, not a regression. Do not wire it into alarms until the table above is
  triaged.
- Deleting the pack goes through the Config service-linked role, which SCPs do not
  bind, but per the 2026-11-04 finding any attempt to remove Config pieces from inside
  a member account is denied, so treat the pack as standing and never let a lab create
  its own.
- Rollback is deleting the `aws_config_organization_conformance_pack` resource from
  the security account, not from the members.
