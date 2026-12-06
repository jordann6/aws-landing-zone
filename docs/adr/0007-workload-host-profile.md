# ADR-0007: A host profile for the workload root

- **Status:** accepted
- **Date:** 2026-12-05

## Context

Two Kubernetes labs now have an LZ mode that lands their own EKS cluster in the
prod VPC (k8s-self-healing-platform ADR-0029, eks-network-segmentation
ADR-0007). They need the prod VPC, its interface endpoints and the TGW
attachment, so egress goes through the firewall. They don't need the reference
workload's own private EKS cluster and Multi-AZ RDS, which would add about
$0.25 an hour and compete for vCPU quota.

The workload root already has `enable_eks` and `enable_rds`, but the gated
pipeline (ADR-0004) plans the committed defaults and has no way to pass
variables. A read-only plan with both off also failed. `ecr.tf` encrypted the
`app` repository with the data-tier CMK, which only exists with `enable_rds`, so
the off path had never worked.

## Decision

1. **`WORKLOAD_PROFILE` repo variable**, beside `HOURLY_STACK_ENABLED`.
   - `host` builds the prod VPC, its endpoints and the TGW attachment, with no
     EKS and no RDS.
   - Anything else (unset included) builds the reference workload, as before.
2. **The profile reaches Terraform through `build_command`.** That's the only
   hook the shared tf-apply, tf-plan and tf-destroy workflows expose, and it runs
   in the root before the plan. `workload/profile.sh` writes the gitignored
   `profile.auto.tfvars`. The workflow picks the command with an expression that
   yields one of two literal strings, so the variable's text never reaches a
   shell, and the script allowlists the profile again.
3. **The host profile skips delivery** in apply, replan and destroy. Its config
   reads the reference workload's EKS issuer and RDS resource ID. The empty
   second-plan check treats a skipped delivery replan as no changes.
4. **The `app` repository** uses the data-tier CMK when it exists, and otherwise
   the AWS managed ECR key. With RDS on, the plan is unchanged.

The profile is changed only while the hourly stack is down. Delivery's state is
empty under the host profile, because it is never applied, so skipping its
destroy leaves nothing behind.

## Session, host profile

1. Set `WORKLOAD_PROFILE=host` and `HOURLY_STACK_ENABLED=true`, then dispatch
   `apply.yml` on main. A reviewer approves network, then workload.
2. The lab applies its own cluster into the prod VPC and runs.
3. The lab tears itself down first, then `destroy.yml` runs, then
   `HOURLY_STACK_ENABLED=false`. Put `WORKLOAD_PROFILE` back once the stack is
   down.

## Consequences

- Infracost, list prices: the host workload is about $227 a month (15 interface
  endpoints, TGW attachment, KMS) and the network root about $434 (Network
  Firewall $288). Together that's about $0.91 an hour, shared by every lab
  proven in the session.
- The TTL guard is unchanged. It watches network and workload whatever the
  profile.
- The reference workload and its proofs are untouched while the variable is
  unset.
