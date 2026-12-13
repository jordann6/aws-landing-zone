# ADR-0011: Forensics account, split from security

- **Status:** accepted (S1c)
- **Date:** 2026-12-12

## Context

The security account is the delegated administrator for GuardDuty, Security Hub,
Detective, Inspector, Macie and Access Analyzer, and the incident runbook also
kept its evidence key and bucket there. Anyone who can administer detection could
therefore reach the evidence, and a compromise of the detection plane could
tamper with the copies an investigation depends on.

## Decision

- **Two accounts, two jobs.** Security detects and routes findings. A dedicated
  `forensics` account (Security OU, platform, cc-0001) holds evidence and runs the
  isolate, snapshot and analyze flow. Vended as one `aws_organizations_account`
  entry, so the org guardrails apply from the first minute.
- **Findings cross one way.** The security-findings topic policy allows the
  forensics account to subscribe, inside the organization only. Nothing in
  forensics can publish into security.
- **Evidence stays in forensics.** The evidence CMK and bucket live there. The
  per-step target roles in workload accounts now trust the forensics runbook roles
  by exact ARN and may use only the key matched by the forensics evidence alias.
- **Snapshots are copied, not shared.** The encrypt step copies each snapshot
  re-encrypted with the forensics CMK, and the key policy grants the encrypt
  step's target role in each workload account. No snapshot is ever shared with a
  broad principal.

## Consequences

- One more account against the org quota (11 of 20).
- A detection-plane admin no longer holds the evidence key.
- The forensics apply role needs bootstrap CI roles in the new account, applied
  by the operator first, like the finops account.

## Proven live (2026-12-13)

A GuardDuty-shaped drill event naming a throwaway prod instance (t3.micro, IMDSv2,
encrypted volume, no role) was sent from the security account.

- The security-findings topic delivered it across accounts to the starter function in
  forensics, and the execution started 7 seconds after the event.
- The execution finished in about 4 minutes. The instance was moved onto the VPC's
  `lz:quarantine` group and tagged `forensics:isolated=true`.
- The volume snapshot was copied in prod and re-encrypted under the forensics account
  key, and the manifest landed in the forensics evidence bucket. The security account
  holds no evidence key.
- Everything created for the drill (instance, both security groups, the proof snapshot,
  the drill rule) was removed afterward, and the `incident/` and `observability/`
  replans were empty.

## Cutover notes

- The old security-account runbook held three manifests from earlier drills. They were
  archived locally before its bucket was emptied and destroyed.
- Two forensic snapshot copies from 2026-12-06 remain in prod, encrypted under the old
  security-account key. That key is scheduled for deletion, so they become unreadable
  when its 7-day window ends unless the deletion is cancelled first.
