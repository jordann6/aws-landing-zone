# ADR-0018: Centralized root access for member accounts

- **Status:** proposed (S0)
- **Date:** 2026-12-15

## Context

Every member account has a root user with its own credentials, and each one is a
standing way into the account that sits outside the SCPs, the break-glass role and
the audit trail the landing zone is built around. AWS IAM centralized root access
lets the management account manage member root credentials and run root-only tasks
through short-lived sessions, so member root users do not need a password, keys or
MFA at all.

Read-only state check on 2026-12-15 from the management account.

- `aws iam list-organizations-features` fails with ServiceAccessNotEnabledException,
  so trusted access for iam.amazonaws.com was not enabled and neither feature was on.
- The service principal was absent from the organization's enabled service list.
- The management account has no access keys and MFA enabled. The member accounts'
  root state could not be read, because OrganizationAccountAccessRole cannot be
  assumed from the management profile. It stays unknown until the first
  `iam list-organizations-features` and the per-account checks below run.

## Decision

- **Trusted access.** Add `iam.amazonaws.com` to the organization's service access
  principals in `accounts/organization.tf`.
- **Both features.** `aws_iam_organizations_features` in
  `accounts/centralized-root-access.tf` enables RootCredentialsManagement and
  RootSessions. The first lets the management account delete and audit member root
  credentials, the second lets it start a privileged root session scoped to one task.
- **No credential removal in Terraform.** Deleting existing root credentials is a
  one-time action per account, so it is done by hand after the apply.

## Consequences

- New accounts can be created with no root credentials, and the existing ones can be
  brought to the same state.
- Root-only tasks (unlock an S3 bucket policy, unlock an SQS queue policy, delete a
  root credential) run through `sts:AssumeRoot` with a task policy, 15 minutes at
  most, and show up in CloudTrail in the management account.
- Management account root is not covered. Its credentials stay as they are, with MFA.
- The apply changes only an organization setting. Rollback is removing the resource
  and the trusted access entry.

## Manual follow-up for Jordan, after the apply

1. Confirm the features are on. `aws iam list-organizations-features` should list
   RootCredentialsManagement and RootSessions.
2. Audit each member account. Run
   `aws sts assume-root --target-principal <member account id> --task-policy-arn arn=arn:aws:iam::aws:policy/root-task/IAMAuditRootUserCredentials`
   from the management account, then use the returned session to call
   `aws iam get-login-profile`, `list-access-keys`, `list-mfa-devices` and
   `list-signing-certificates` for the root user. Keep the session credentials out
   of shell history and chat.
3. Remove what is found. Start an `sts:AssumeRoot` session with
   `arn:aws:iam::aws:policy/root-task/IAMDeleteRootUserCredentials` and delete the
   login profile, access keys, signing certificates and MFA devices of each member
   root user. Do one account at a time, starting with sandbox, and finish with prod.
4. Check that each member now reports no root credentials, and that the
   break-glass role still works before moving on to the next account.
5. Record the result in this ADR and change the status to accepted.
