# ADR-0019: IAM Identity Center delegated administration in the security account

- **Status:** proposed (S0)
- **Date:** 2026-12-15

## Context

The IAM Identity Center instance (organization instance, created 2026-07-04) is
owned by the management account. Until now every permission set and account
assignment change meant signing in to management, the one account that should be
touched least. `sso.amazonaws.com` trusted access is already enabled on the
organization, and no delegated administrator is registered for it. Security and
finops are the only delegated administrators today (Config, and the cost services).

## Decision

- **Delegate to the security account.** `aws_organizations_delegated_administrator`
  registers security for `sso.amazonaws.com` in `accounts/delegated-admins.tf`. Security
  already administers the detection and audit services, holds the SecurityAudit
  persona, and is the account whose access is reviewed most. A dedicated identity
  account would be cleaner at larger scale, but it would add an account and a
  baseline for no gain in a single-operator organization. Shared-services was
  rejected because it hosts workload plumbing and is a wider blast radius for an
  identity control plane.
- **No other change.** The registration is the whole change. The permission sets,
  assignments and the break-glass role are unchanged and stay in their current roots.

## Consequences

- Permission set and assignment management can be done from security. Moving the
  existing Terraform that manages them out of management is a separate step.
- **The instance stays in management.** Delegation does not move it, and the
  instance cannot be moved without deleting and recreating it.
- **Some actions stay management-only.** Per AWS, a delegated administrator cannot
  provision or modify permission sets in the management account itself, cannot
  delete the instance, change the identity source in the way that needs the
  management account, or enable or disable Identity Center. Assignments to the
  management account stay managed from management.
- **Privilege concentration.** Anyone who can administer Identity Center in
  security can grant access to member accounts, so the security account's access
  must stay as tight as management for this purpose. The existing SCPs that
  protect the break-glass role still apply.
- **One delegate at a time.** Only one account can be the Identity Center delegated
  administrator. Rollback is removing the resource, after moving any work that
  depends on it back to management.
