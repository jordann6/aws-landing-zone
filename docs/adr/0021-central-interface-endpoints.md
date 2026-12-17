# ADR-0021: Central interface endpoints in the hub VPC

- **Status:** proposed (S1b), plan only, not applied
- **Date:** 2026-12-15

## Context

Every interface endpoint bills about $0.01 per hour per availability zone, plus
$0.01 per GB processed, whether or not anything calls it. The hub VPC already
carried seven endpoints, but only for itself, because AWS private DNS for an
endpoint resolves inside the one VPC that owns it. The prod spoke therefore runs
its own set, 13 endpoints across 2 AZs, which is 26 billed endpoint-AZs. Each new
spoke would repeat that.

The Transit Gateway already connects every spoke to the hub, so the network is
there. What was missing is DNS that points a spoke at the hub's endpoints, a
security group that admits spoke addresses, and a return route.

## Decision

- **Shared endpoints in the hub.** `network/endpoints.tf` keeps the interface
  endpoints in the hub VPC, now driven by `endpoint_services`. The default is the
  minimal set below.
- **Our own private hosted zones.** With `share_endpoint_dns` on, the endpoints
  stop using AWS private DNS. One private hosted zone per service name
  (`ssm.us-east-1.amazonaws.com` and so on) holds an alias A record, apex and
  wildcard, to the endpoint. The hub VPC is associated with each zone.
- **Spokes associate the zones.** `workload/central-endpoints.tf` authorizes the
  prod VPC from the network account and associates it, behind
  `use_central_endpoints` (default false). Another spoke repeats the same two
  resources. `ignore_changes = [vpc]` on the zones keeps the network root from
  removing associations it does not own.
- **Security group and route.** The endpoint security group admits HTTPS from the
  hub and `endpoint_client_cidrs` (prod `10.3.0.0/16`). The endpoint subnet gets
  `10.0.0.0/8` via the Transit Gateway so replies find their way back.
- **Minimal set.** `ssm`, `ssmmessages` and `ec2messages` for Session Manager with
  no bastion, `logs` for CloudWatch Logs, and `secretsmanager`. ECR (`ecr.api`,
  `ecr.dkr`) is opt-in through `endpoint_services`, because only a spoke that
  pulls images needs it, and the S3 gateway endpoint is free and stays.

## Cost estimate

Figures are us-east-1 list prices from memory and must be checked against the
AWS pricing page before relying on them. Month means 730 hours, the demo hub uses
one AZ, and data processing is excluded because lab traffic is negligible.

| Option | Endpoint-AZs | Per hour | Per month |
|---|---|---|---|
| Today, hub set of 7 plus prod's own 13 across 2 AZs | 33 | $0.33 | about $241 |
| Central, minimal 5 in one AZ | 5 | $0.05 | about $37 |
| Central, minimal 5 plus ECR (7) | 7 | $0.07 | about $51 |
| Central, minimal 5 in two AZs | 10 | $0.10 | about $73 |

Add $0.50 per month for each hosted zone, $2.50 for five. Alias records to an
endpoint are not charged. The hub layer is hourly and destroyed between demos, so
real spend is the hourly figure times the hours up. Each extra spoke that joins
the shared set saves its own set, for prod about $190 per month if it ran all day.

## Consequences

- Spoke to endpoint traffic arrives on the VPC local route, so it does not pass
  Network Firewall. The firewall inspects internet egress, and the endpoints only
  reach AWS APIs, so this is accepted, and the endpoint security group plus
  endpoint policies are the control. A default endpoint policy allows all
  principals in the VPC, so a per-service policy scoped to the organization
  (`aws:PrincipalOrgID`) is the next hardening step and is not in this change.
- Single AZ is a demo choice, as elsewhere in `network/`. Production would place
  an endpoint ENI in every AZ, which doubles the hourly cost shown above.
- A spoke must not keep its own private-DNS endpoint for a service it takes from
  the hub, since the name would have two answers. Enable `use_central_endpoints`
  and drop that service from `workload_interface_endpoints` in the same change.
- The change makes the hub endpoints depend on the Transit Gateway attachment for
  the return route, so the layer applies in the same order as today.
- The DNS exfiltration lab scenario also waits on S1b and will need a resolver path
  that spokes share, which the hosted zones begin to provide.
- Rollback is `share_endpoint_dns = false`, which restores AWS private DNS in the
  hub and removes the zones, plus `use_central_endpoints = false` in the spoke.

## Not proven

Validated and planned only. Nothing was applied, so resolution from a spoke, the
return route and the Session Manager path through the hub are untested.
`terraform plan -lock=false` on `network/` shows 79 to add, 0 to change, 0 to
destroy because the hourly layer is not deployed, 21 of them from this change.
