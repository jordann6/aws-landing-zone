# ADR-0013: Account-level S3 Block Public Access through an organization S3 policy

- **Status:** proposed (S0)
- **Date:** 2026-12-15

## Context

The cloud-security-lab (scenario 08) found that no account in the organization has
account-level S3 Block Public Access, sandbox and prod included. A public bucket
policy and turning off bucket-level Block Public Access both succeeded in sandbox.
The root SCP `deny-public-s3` only denies changing the account setting to anyone but
the break-glass role, so it protects a setting that was never created.

## Decision

- **One organization S3 policy.** `block-public-access-all` assigns `all`, which turns
  on BlockPublicAcls, BlockPublicPolicy, IgnorePublicAcls and RestrictPublicBuckets in
  every account. It is attached at the organization root, so new accounts inherit it.
- **Provider 6.x.** The `S3_POLICY` type is not accepted by AWS provider 5.100, so the
  `accounts/` root moves to `~> 6.0`. The plan across the major bump showed no other
  change.
- **Keep the SCP.** `deny-public-s3` stays as a second layer that stops a principal
  from relaxing an account setting.

## Consequences

- Public buckets are blocked, not just detected. Scenario 08 should now fail at the API.
  Rerun it and replace the "bucket half was NOT blocked" evidence.
- RestrictPublicBuckets ignores public and cross-account access on buckets whose
  policies grant it to everyone. A bucket that relies on that (a static site served
  without CloudFront origin access) would stop working. None is known in this
  organization, and the sites use CloudFront origin access control.
- AWS documents that managing Block Public Access per account is not compatible with
  the S3 policy type, so any later per-account setting would have to be removed first.
- Rollback is a single change to `none` or detaching the policy.
