# ADR-0012: Security Hub central configuration

- **Status:** proposed (S1d)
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
