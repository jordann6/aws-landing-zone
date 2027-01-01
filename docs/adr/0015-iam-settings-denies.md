# ADR-0015: Account-level IAM settings are break-glass only

- **Status:** proposed (S0)
- **Date:** 2026-12-15

## Context

Nothing stops a member account principal from weakening the account password policy,
deleting it, renaming the account alias, or changing the STS token version
preferences. The CIS password controls (1.8, 1.9) are only as strong as the next
`iam:DeleteAccountPasswordPolicy`. ADR-0010 deferred this control because it can lock
out working automation, and named the decoy-key tripwire as the case to check.

## Decision

- **A statement, not a sixth SCP.** The root holds five policies, the ORG-4 limit
  (FullAWSAccess, deny-root-user, deny-leave-org, deny-disable-detective,
  deny-public-s3). A count of the organization on 2026-12-15 shows 11 SCPs in total
  and the root at the limit, so a new policy would fail the gate.
- **Folded into `deny-public-s3`.** It already holds the same pattern, an
  account-level setting that only OrganizationAccountAccessRole may change. The new
  statement `AccountIamSettingsAreBreakGlassOnly` denies `iam:UpdateAccountPasswordPolicy`,
  `iam:DeleteAccountPasswordPolicy`, `iam:CreateAccountAlias`, `iam:DeleteAccountAlias`
  and `iam:SetSecurityTokenServicePreferences` to everyone else. The policy description
  changes to say so. The policy name is kept, since renaming means replacing an
  attached root policy.
- **One exemption, the break-glass role,** matching the other detective and settings
  guards. Region lockdown already exempts `iam:*`, so the two do not interact.

## The decoy-key tripwire

The tripwire in aws-incident-forensics was checked and needs no exemption. It creates
a zero-permission IAM user and an access key, which are user-level actions this
statement does not touch, and its Lambda role only reads SSM and starts a state
machine. Nothing in it sets a password policy, alias or token preference, and the
decoy key itself can do nothing but `sts:GetCallerIdentity`. The deny is scoped to
account settings for that reason. Denying `iam:CreateUser` or `iam:CreateAccessKey`
would have broken the tripwire, so those stay out of scope. If the deployer role ever
needs one of the five actions, add its ARN to the `ArnNotLike` list in a separate
change.

## Consequences

- The management account is not bound by SCPs. Its password policy
  (`terraform/root-hardening.tf`) keeps applying through the org-apply role, and
  no member account manages one today, so no automation changes.
- A member account that wants a password policy has to use break-glass, or the
  control moves to the management account.
- Rollback is removing the statement. The change is an in-place update of one
  policy, with no new attachment.
- Proof after apply is to call `iam:UpdateAccountPasswordPolicy` from a non-break-glass
  role in the sandbox and expect AccessDenied, then repeat as the break-glass role.
