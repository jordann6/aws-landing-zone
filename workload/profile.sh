#!/usr/bin/env bash
# profile.sh: write profile.auto.tfvars for the workload root (ADR-0007).
#
#   reference  the LZ's own reference workload: private EKS, Multi-AZ RDS and
#              the data tier around them (the default, unchanged behaviour)
#   host       the prod VPC, its endpoints and TGW attachment only, for a lab
#              that brings its own cluster (k8s-self-healing-platform ADR-0029,
#              eks-network-segmentation ADR-0007). No EKS, no RDS.
#
# Run as part of build_command, so CI plans the profile the WORKLOAD_PROFILE
# repo variable names. The workflow passes a literal word chosen by an
# expression, never the variable's raw text; this allowlist is the second check.
set -euo pipefail
profile="${1:-reference}"
case "$profile" in
reference) eks=true rds=true ;;
host) eks=false rds=false ;;
*)
	echo "profile.sh: unknown profile '$profile' (reference or host)" >&2
	exit 1
	;;
esac
cd "$(dirname "$0")"
printf 'enable_eks = %s\nenable_rds = %s\n' "$eks" "$rds" >profile.auto.tfvars
echo "profile.sh: workload profile $profile (enable_eks=$eks, enable_rds=$rds)"
