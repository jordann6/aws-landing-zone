# ADR-0014: Protect the platform roles with an organization SCP statement

- **Status:** proposed (S0)
- **Date:** 2026-12-15

## Context

The member accounts carry three roles the whole pipeline depends on, `gha-plan`,
`gha-apply` and `OrganizationAccountAccessRole`. Today the only thing stopping a
principal from rewriting their trust or permissions is the `ProtectCIAndBreakGlassRoles`
deny inside the member `gha-apply` role. That guard binds one principal. Any other
admin session, a compromised workload role with `iam:*`, or a future role, could
still loosen `gha-apply`, widen `gha-plan`, or delete the break-glass role.

## Decision

- **Merge into an existing SCP, do not add one.** `list-policies` shows 11 SCPs
  (10 custom plus FullAWSAccess), well under the 1000 per organization quota, but
  the organization root is at the 5 per target limit (FullAWSAccess, deny-root-user,
  deny-leave-org, deny-disable-detective, deny-public-s3). ORG-4 fails a sixth
  attachment. A new statement `DenyModifyingPlatformRoles` goes into
  `deny-disable-detective`, the same way the CloudTrail guard did. The policy grows
  from 2900 to about 3900 characters, under the 5120 limit.
- **Scope.** Denies attach, detach, put and delete role policy, update trust,
  update role, delete role, set or remove the permissions boundary, and tag or
  untag, on `gha-plan`, `gha-apply` and `OrganizationAccountAccessRole` in every
  member account.
- **Exempt principals.** `OrganizationAccountAccessRole` (the operator's break-glass
  path, every use lands in the org trail, and bootstrap runs through it) and the
  Identity Center `break-glass` persona. The CI roles are not exempt, so CI cannot
  loosen itself.
- **Deliberately not covered.** The management account is outside every SCP, so its
  `gha-plan` and `gha-apply` rely on the IAM guards in `bootstrap`. The GitHub OIDC
  providers and the roles created by the delivery and finops roots are not listed,
  because CI creates and destroys them every run and a deny would break the hourly
  stack. They stay under their permissions boundary and the existing IAM guard.

## Consequences

- Only the break-glass principals can change the platform roles. Editing
  `bootstrap/modules/member-ci-roles` must be applied locally through
  `OrganizationAccountAccessRole`, as it already is.
- Rollback is removing the statement from `accounts/policies/deny-disable-detective.json`.
- Proof after apply, from a non-exempt session, `iam:TagRole` on `gha-plan` returns
  an explicit deny, and the same call through `OrganizationAccountAccessRole` succeeds.
