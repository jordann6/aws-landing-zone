# ADR-0010: Guardrail hardening and policy staging

- **Status:** accepted (S0a: detective denies, trusted access, staging OUs). Platform-role
  protection, RCP data perimeter and IAM-settings denies follow as separate changes.
- **Date:** 2026-12-12

## Context

The org gained detection services faster than it gained protection for them.
`deny-disable-detective` covered Config, GuardDuty, Security Hub, Access Analyzer
and CloudTrail, but nothing stopped a member-account admin from disabling Macie,
Detective or Inspector, or from removing the delegated administrator that makes
the others work. S1 turns those services on org-wide, so the denies have to land
first or the first thing S1 builds can be switched off by the accounts it watches.

Separately, every SCP change went straight to its real target. A bad statement in
a root-attached policy affects all ten accounts at once.

## Decision

- **Detective denies first.** `deny-disable-detective` gains Macie, Detective and
  Inspector disable actions and the actions that remove a delegated administrator.
  It stays one root-attached policy at about 2 KB of the 5,120-character limit,
  so no SCP slot is spent. Trusted access for the three services is enabled in
  `organization.tf` so S1's delegation does not read as drift.
- **Two new OUs.** `PolicyStaging` holds a test account while a new SCP or RCP is
  attached and exercised, and only then is the policy promoted. `Exceptions` holds
  accounts with a documented, time-boxed exemption, so an exception is a place and
  not a condition buried in a shared policy. Both are empty and cost nothing.

## Not done here, on purpose

- **Delegated administrator consolidation.** GuardDuty and Security Hub delegation
  already lives in `terraform/detective.tf`. Moving those resources into
  `accounts/` is state surgery for no behavioral gain, so new delegations are
  declared where the service is configured.
- **IAM-settings denies and the RCP data perimeter.** Both can lock out working
  automation (the decoy-key tripwire creates an IAM user on purpose). Each gets its
  own change with a Policy Staging trial first.
