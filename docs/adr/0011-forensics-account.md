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

## Not done here

- The `aws-incident-forensics` repo still has to be pointed at the new deploy role
  and proven end to end, then torn down.
