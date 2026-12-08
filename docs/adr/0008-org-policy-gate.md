# ADR-0008: Check the organization at pull-request time, not only at the API

- **Status:** accepted
- **Date:** 2026-12-08

## Context

SCPs enforce at the AWS API, after a change has merged and applied. The
mistakes that break them are made earlier, in a pull request to `accounts/`, and
Terraform plans most of them without complaint.

- **A sixth SCP on a target.** The root and the Workloads OU each already carry
  five SCPs, counting FullAWSAccess, which is the most AWS allows. A sixth
  attachment plans cleanly and fails at apply, after the merge.
- **A required SCP moved off the root.** Prod alone carried the CloudTrail
  tampering deny while a code comment called it organization-wide (README,
  finding 7). Review missed it because an OU attachment still reads as
  "attached".
- **A region lockdown that locks out the org.** Dropping `sts:*` or `iam:*`
  from `region_exempt_actions` cuts every locked account off from its global
  control plane, the break-glass AssumeRole included.
- **A lost statement.** The CloudTrail tamper guard is a statement inside
  deny-disable-detective, not its own policy, because the root is at the limit.
  An edit to that file can drop it and every other check still passes.
- **SCP JSON nobody scanned.** The bodies load with `file()`, so the HCL-level
  OPA suite never saw them.

The static gates already ran OPA on every root, but only for tags and CostCenter.

## Decision

Add a second layer that reads the organization's code on every pull request, and
split the rules by who owns them.

- **Generic AWS Organizations rules go in platform-guardrails v1.12.0,** so any
  org repo gets them. ORG-4 fails a target over five SCPs, counting
  FullAWSAccess and resolving attachments by reference, so tag and declarative
  policies do not count and `for_each` expansion does. ORG-5 warns on an SCP
  nothing attaches. SCP-1 requires Deny-only statements. SCP-2 fails an
  unconditional deny of everything, unless the Sid is allowlisted.
- **This org's rules go in this repo's `policy/`.** ORG-1 requires every account
  map entry to land in a declared OU, never Suspended, with `gated` and
  `enabled` set. ORG-2 requires the four organization-wide SCPs on the root.
  ORG-3 keeps `iam`, `organizations`, `sts` and `support` in the region
  exemptions and requires a non-empty `allowed_regions`. SCP-3 keeps
  DenyCloudTrailTampering in the detective policy. The HCL rules apply only to
  the root that declares the organization, so the other twelve roots are
  unaffected.
- **The SCP JSON is scanned.** `static_accounts` sets `scp_policy_glob`, and
  `policy/scp-allowlist.yaml` allowlists the Suspended OU freeze by Sid.
- **Each rule is proven against the real organization.** The `policy_selftest`
  job, also run as `make policy`, runs the Rego unit tests, requires the real
  `accounts/` to pass, then breaks copies of it seven ways and requires the
  exact rule IDs for each.

## Alternatives rejected

| Option | Why not |
| ------ | ------- |
| Rely on the SCPs and review | Every case above passed review or plans cleanly. The SCP limit fails at apply, after merge, and an OU attachment that should be at the root only fails when an account outside that OU does the thing the SCP was meant to stop. |
| Policy on the plan JSON instead of HCL | It would resolve `each.*` targets and the `.tftpl` templates, but it needs credentials and a plan per PR. The static layer runs credential-free on any PR, and counting from HCL matched a hand count on the real organization. The rule skips any target it cannot resolve, so it can miss a problem but never report a false one. |
| Every rule in this repo | ORG-4, ORG-5, SCP-1 and SCP-2 are true for any AWS organization. Keeping them in this repo would make the next org repo copy them. |
| Every rule in platform-guardrails | ORG-1 to ORG-3 and SCP-3 encode this org's account map, root policies and exemptions. The shared suite would turn every other caller red. |
| Allowlist by file name | SCP rules see one document at a time, without its path. A Sid also survives a rename, and it names the exact statement a reviewer is waving through. |

## Consequences

- The `.tftpl` SCPs (region lockdown, IMDSv2, encrypted EBS, EC2 baseline) are
  not scanned as JSON, since rendering needs Terraform values. ORG-3 covers the
  region lockdown's inputs in HCL instead.
- A `target_id` built from `each.*` is skipped by ORG-4. Today only the EC2
  declarative policy attaches that way, and it does not count toward the SCP
  limit.
- The rules here reuse helpers from the shared suite, so they are pinned
  together. A guardrails bump runs `policy_selftest` against the new SHA before
  it merges.
- The org is at the SCP limit on the root and Workloads. The next
  organization-wide control has to fold into an existing policy, and ORG-4 now
  fails the pull request that tries otherwise.
- Revisit if the accounts root moves to Account Factory for Terraform or Control
  Tower, where the account map and the root attachments are no longer this
  repo's code.
