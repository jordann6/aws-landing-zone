# ADR-0022: VPC IPAM with an organization top-level pool and regional pools

- **Status:** proposed (S1b)
- **Date:** 2026-12-15

## Context

The address plan lives in prose (`docs/multicloud-networking-design.md` section 4 and
ADR-0006) and in hard-coded defaults in `network/`, `workload/` and `standby/`. Nothing
stops a new VPC from reusing a range, and the plan has already drifted once, because the
standby VPCs took `10.10.0.0/16` and `10.20.0.0/16` without being written into it. ADR-0006
also commits the on-prem side to a single `10.0.0.0/12` summary, so any VPC outside it breaks
that promise.

The constraint that binds is that nothing may be re-addressed. Every VPC and subnet that
exists keeps its CIDR, and the pools are built around them.

## Decision

- **A new persistent `ipam/` root** with its own state key, beside `finops/`. It is not part
  of the hourly network teardown, because IPAM holds the allocation history.
- **The network account is the delegated administrator.** It already owns the Transit Gateway
  and the RAM share for it, so address management sits next to connectivity. Management
  registers the administrator with `aws_vpc_ipam_organization_admin_account`, and
  `ipam.amazonaws.com` trusted access is listed in `accounts/organization.tf` so it does not
  read as drift. The finops root set the precedent of registering a delegated admin from its
  own root rather than from `accounts/`.
- **One IPAM, operating regions `us-east-1` and `us-west-2`.** The second is the standby
  region the accounts SCP already exempts.
- **Pools**

| Pool | CIDRs | Holds |
| ---- | ----- | ----- |
| top (no locale, not shared) | `10.0.0.0/12`, `10.20.0.0/16` | the whole plan |
| us-east-1 | `10.0.0.0/13`, `10.10.0.0/16` | hub 10.0, dev 10.1, test 10.2, prod 10.3, sandbox 10.4, growth 10.5 to 10.7, standby primary 10.10 |
| us-west-2 | `10.12.0.0/14`, `10.20.0.0/16` | new west spokes 10.12 to 10.15, standby secondary 10.20 |

  `10.8.0.0/15` and `10.11.0.0/16` are left unallocated in the top pool as spare room. Each
  regional pool defaults to a `/16` and allows `/16` to `/24`, and has `auto_import` on, so
  existing VPCs inside it come under management with no change to them.
- **Shared over RAM to the whole organization**, regional pools only. The top pool is never
  shared, so no account can draw from the summary directly. RAM organization sharing is already
  on (`accounts/ram.tf`), so there are no invitations to accept.
- **Advanced tier.** The free tier does not integrate with Organizations or manage other
  accounts, so it cannot do what this decision is for.

## Overlaps found

1. **`standby/` secondary VPC `10.20.0.0/16` is outside `10.0.0.0/12`.** ADR-0006 promises the
   on-prem side that everything is inside the `/12`. Not re-addressed. The top pool carries it
   as a second CIDR, and if hybrid is ever built the DX allowed prefix list needs one more
   entry for it, or the VPC moves into `10.12.0.0/14` while it is still a throwaway lab.
2. **`standby/` primary VPC `10.10.0.0/16` was never in the plan.** It sits inside the "10.5 and
   onward reserved" range. A plain `10.8.0.0/13` west pool would have contained it, which is
   why it is pinned to the east pool and the west pool starts at `10.12`.
3. **`network/routing.tf` routes `10.0.0.0/8`**, wider than the `/12` plan, so `10.20.0.0/16`
   reaches the firewall today. Harmless, listed so a future narrowing to `/12` does not break
   the standby VPC.
4. **Azure and GCP reuse the same ranges by design** (design doc section 1, no cross-cloud
   link). IPAM is AWS only and does not see them. This is intended, not a defect.
5. **Inside `10.3.0.0/16`** the EKS node, data, app and TGW subnets, the service range
   `10.3.32.0/19` and the pod range `10.3.64.0/18` do not overlap each other.

No overlap exists between the existing VPCs. The hub and spokes are disjoint `/16`s.

## Cost

IPAM advanced tier bills per active IP address in managed resources, about $0.00027 per IP per
hour at the last published rate, so roughly $0.20 per IP per month (check the VPC pricing page
before applying, the rate is not read from the API). An active IP is an address assigned to an
ENI, an EC2 instance or a similar resource in a monitored VPC. This landing zone is small and
mostly torn down, so a few dozen active IPs while a demo is up is single-digit dollars a month,
and near zero when the hourly layers are destroyed. The pools, scopes and RAM share are free.
Growth is linear in live IPs, so a large EKS node group or pod networking in VPC IPs is what
would move it. The free tier avoids the charge but cannot be used here.

## Alternatives rejected

| Option | Why not |
| ------ | ------- |
| Keep the plan in the doc only | It already drifted once, and nothing enforces it at VPC creation. |
| IPAM in the management account | Management should hold as little as possible. A delegated administrator is the pattern the other services use. |
| IPAM in `terraform/` or `network/` | `network/` is destroyed after each demo, which would drop the allocation history. |
| Re-address the standby VPCs into the plan | They are deployed and proven, and nothing is gained by moving them now. The exception is recorded instead. |
| Static `aws_vpc_ipam_pool_cidr_allocation` for each existing VPC | Collides with `auto_import`, which already records them. |

## Consequences

- New VPCs should pass `ipv4_ipam_pool_id` from the pool outputs instead of a literal CIDR.
  Moving `network/`, `workload/` and `standby/` over to that is a separate change per root and
  is not part of this one.
- The accounts root applies first (trusted access), then `ipam/`. The network account must be
  vended (`full_account_set`).
- IPAM shows discovered VPCs that fall outside a pool as noncompliant, which is the signal
  this was built to give. Revisit the advanced tier if the bill passes a few dollars a month.
- Tested only with `terraform plan` so far. Nothing was applied.
