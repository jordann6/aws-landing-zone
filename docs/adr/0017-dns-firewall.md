# ADR-0017. Route 53 Resolver DNS Firewall per VPC

- **Status:** proposed (S1b)
- **Date:** 2026-12-15

## Context

DNS is an open egress path. The hub inspection firewall filters TLS server names and
HTTP hosts, but a lookup for a malware or command and control domain, or data encoded
into a query name, is answered by the VPC resolver before any of that applies. The
DNS exfiltration scenario in the cloud-security-lab waits on a control that can block
and log at the resolver.

The zone has two VPCs with an internet path, the hub inspection VPC in the network
account and the prod workload VPC in the prod account. The standby VPC has no
internet or NAT path and is left out.

## Decision

- **Per-VPC association, not Firewall Manager.** Firewall Manager bills $100 per policy
  per region per month, and `terraform/fms.tf` already keeps its one policy off for the
  same reason. A DNS Firewall policy would be a second $100 line for two VPCs. The
  administrator association already exists, so turning on an org-wide DNS Firewall
  policy later is one more `aws_fms_policy` of type `DNS_FIREWALL`, and the per-VPC
  rule groups can then be deleted. A RAM-shared rule group was also rejected, since each
  VPC would still need its own association and the share adds a cross-account dependency
  to two roots that are created and destroyed on a schedule.
- **Two files, one per root.** `network/dns-firewall.tf` and `workload/dns-firewall.tf`
  are the same shape, matching how `flow-logs.tf` is already repeated in each root. A
  shared module was skipped because the CI path filters are per root and would not
  trigger on a module outside it.
- **Block two AWS managed lists.** `AWSManagedDomainsMalwareDomainList` and
  `AWSManagedDomainsBotnetCommandandControl`, action BLOCK with an NXDOMAIN answer. The
  list ids are AWS-owned and were identical in the management and network accounts.
  They are variables, so adding the GuardDuty or aggregate list is a map entry.
- **Fail closed.** `firewall_fail_open` is set to DISABLED, the service default, so a
  firewall evaluation failure returns SERVFAIL, not an unfiltered answer.
- **Query logging to CloudWatch Logs.** One log group per VPC (`/vpc/hub-dns-queries`,
  `/vpc/prod-dns-queries`) beside the flow log groups, 14 day retention, same Checkov
  skips as the flow log groups. Query logs carry the firewall verdict, so allowed
  lookups and blocks land in one place.
- **Rides the existing layers.** The hub and prod roots are the timed layers, so the
  firewall is created and destroyed with them. Nothing is added to the always-on
  governance roots.

## Consequences

- The cost is the per-query charge on lookups from these VPCs plus log ingestion, so a
  short demo is cents. Confirm current rates on the DNS Firewall pricing page, which was
  not checked from this session.
- A block only applies to the VPC resolver, so a workload that talks to a public
  resolver by IP bypasses it. The hub Network Firewall and the segmentation policies
  govern that path, not this control.
- The managed lists catch known bad domains only. Exfiltration to a fresh domain needs a
  custom rule, for example an allow list for sensitive subnets, which the lab scenario
  should drive out. The query logs are the evidence source for it.
- Nothing is applied. Applying means a plan in each root, run through the gated apply
  workflow.
- Rollback is `dns_firewall_enabled = false`, which removes every resource in this ADR.
