# ADR-0012: Security Hub central configuration

- **Status:** accepted (S1d, applied and proven)
- **Date:** 2026-12-13

## Context

S1 put Security Hub under the security account with `auto_enable = true` in LOCAL
mode. That setting only enrolls accounts created after it was switched on. Checking
before S2 showed the Security Hub member list held two accounts, so eight of the ten
existing accounts, sandbox included, were never enrolled. CIS 3.0 and FSBP scored the
security account and almost nothing else, and Config in sandbox had no rules because
the standards create them on enrollment.

## Decision

- **Central configuration.** The organization configuration moves to CENTRAL with
  `auto_enable = false` and `auto_enable_standards = NONE`, which CENTRAL requires.
- **One baseline policy.** `lz-baseline` enables Security Hub with CIS 3.0, CIS 1.4.0
  and FSBP, associated with the organization root, so every current and future account
  follows it with no per-account step.
- **Finding aggregation on.** CENTRAL requires it. It is set to all regions, which
  costs nothing and only matters where Security Hub is enabled.
- **No destroy, no score gap.** The three per-account standards subscriptions leave
  Terraform state with `removed { destroy = false }`, so the standards stay on while
  ownership passes to the policy.

## Consequences

- Security Hub and the Config rules behind each standard start billing in eight more
  accounts. S1 priced Security Hub at about 3.48 over 30 days for the whole org, so
  expect that to rise roughly in proportion to enrolled accounts.
- A policy error now affects every account at once. The first apply is watched, and a
  new standard is added to the policy and not to individual accounts.
- S2 scenarios that expect a Config or Security Hub detection in sandbox become possible.

## Rollback

Set the organization configuration back to LOCAL and delete the association. Accounts
revert to self-managed and keep their current standards.

## Proof

What happened when this was applied, and what was seen afterward.

- **First apply failed, then was fixed.** The first apply (PR #78) created the
  finding aggregator and switched the organization configuration to CENTRAL, then
  failed creating `lz-baseline` because `security_controls_configuration` must be
  defined when the service is enabled. PR #79 added the block with no controls
  disabled. The plan against live state was 2 add, 0 change, 0 destroy, and the
  second apply went through.
- **Standards kept on through the handover.** The `removed { destroy = false }`
  blocks left the three per-account subscriptions out of state without
  disabling them, so no score gap was introduced.
- **Sandbox now detects.** Before this change sandbox had no Config rules from
  the standards. In the lab, an open SSH security group in sandbox was flagged by
  Config 138 seconds after creation and reached Security Hub as control EC2.18
  at 172 seconds. That scenario could not have passed before this ADR.
- **Inspector findings arrive too.** An old Amazon Linux 2 image pushed to a
  sandbox ECR repository produced an Inspector finding in 186 seconds and a
  Security Hub finding in 217 seconds, 20 findings in total.
- **Cost.** The S1 price read before this change was 3.48 dollars for Security
  Hub over 30 days. The post-change figure has not been read yet, so the
  Consequences estimate above is still a forecast.

### Open observations

- `list-members` in the security account does not list sandbox even though its
  rules exist and its findings arrive. Harmless, but unexplained.
- A Macie finding for fake PII reached Macie in the security account but no
  Macie finding showed in Security Hub after about 30 minutes, though publishing
  of classification findings is on. This is a separate path from the standards
  and is under investigation.
