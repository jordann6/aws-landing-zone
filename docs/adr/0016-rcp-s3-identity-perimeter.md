# ADR-0016: S3 identity perimeter as an organization Resource Control Policy

- **Status:** proposed (S0), plan reviewed, not applied
- **Date:** 2026-12-15

## Context

Service control policies limit what our own principals can do. They say nothing about
who else can reach our data. A bucket policy or ACL in a member account can still
grant an account outside the organization, and Block Public Access (ADR-0013) only
covers public grants, not named outside accounts. A Resource Control Policy sits on
the resource side and caps access no matter what the bucket policy says.

## Decision

- **One RCP, S3 only.** `rcp-s3-identity-perimeter` denies `s3:*` on every resource
  unless the caller is in this organization (`aws:PrincipalOrgID`) or is an AWS
  service principal (`aws:PrincipalIsAWSService`). Both tests use the `IfExists`
  form, so anonymous requests, which carry neither key, are denied too.
- **Escape hatch by tag.** A bucket tagged `dp:exclude:identity = true` is exempt.
  Nothing in this repo uses it. It exists so a documented exception does not need a
  policy edit.
- **Attached at the root by default.** `rcp_data_perimeter_targets` takes a list of
  OU ids for a staged rollout, Sandbox first.
- **Enabling the policy type is part of the change.** `RESOURCE_CONTROL_POLICY` is
  not yet enabled in the organization root, so the plan also adds it to
  `enabled_policy_types`.
- **Not STS, KMS or SQS.** STS is unsafe because GitHub OIDC CI roles are assumed by
  federated principals that carry no org id, so a deny would break every pipeline.
  KMS and SQS have no known outside-account use here, but nothing is gained until a
  second pass can test them, so they wait.

## Service access, checked against the repo

Every service writer in this repository uses a service principal, which is exempt.

| Writer | Principal in the bucket policy |
| --- | --- |
| Organization CloudTrail | cloudtrail.amazonaws.com |
| AWS Config delivery | config.amazonaws.com |
| Cost and usage export | bcm-data-exports.amazonaws.com |
| WAF and flow log delivery | delivery.logs.amazonaws.com |
| Macie, GuardDuty, Backup, Inspector | service linked roles inside org accounts, or service principals |
| CloudFront origin access control | cloudfront.amazonaws.com |

Not found in the repo, so not handled. Classic ELB access logs in older regions are
written by a regional AWS account, not a service principal, and would be denied. Any
bucket that must receive them needs the exemption tag.

## Consequences and blast radius

- **Scope is every S3 request in every member account.** A mistake is an outage
  across accounts, and a deny cannot be fixed from a bucket policy, only here.
- **The management account is not covered.** RCPs do not apply to its resources, so
  the Terraform state bucket there is not protected by this policy.
- **Cross-org access breaks.** Any other personal AWS account outside the
  organization that reads or writes a member bucket stops working. None is known.
- **Presigned URLs** keep working because they act as the signing principal.

## What to test before the root attach

1. Apply to the Sandbox OU only, using `rcp_data_perimeter_targets`.
2. From a sandbox role, read and write a bucket. Expect success.
3. From an account outside the organization, read a bucket that grants it. Expect an
   explicit deny from the RCP.
4. Confirm the next CloudTrail, Config, CUR and WAF log deliveries land, and that
   CloudFront origin access control still serves the sites.
5. Run a CI pipeline end to end, including Terraform state access.
6. Tag a bucket `dp:exclude:identity = true` and confirm the outside account gets in.

Rollback is detaching the policy, which takes effect within minutes.
