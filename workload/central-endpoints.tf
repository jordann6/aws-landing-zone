# Spoke side of the centralized endpoints (ADR-0021). Associates this VPC with the
# private hosted zones the network root publishes, so ssm, logs and the rest
# resolve to the shared endpoints in the hub. Off by default, because it only
# makes sense after the network root has applied the shared zones, and because a
# VPC that still has its own private-DNS endpoint for the same service would have
# two answers for one name. Turn it on together with an emptied
# workload_interface_endpoints list for the services the hub provides.

variable "use_central_endpoints" {
  description = "Resolve AWS service names to the shared hub endpoints by associating this VPC with the hub's endpoint zones."
  type        = bool
  default     = false
}

locals {
  central_endpoint_zone_ids = var.use_central_endpoints ? try(data.terraform_remote_state.network.outputs.endpoint_zone_ids, {}) : {}
}

# The zone lives in the network account, so it must first authorize this VPC.
resource "aws_route53_vpc_association_authorization" "central" {
  for_each = local.central_endpoint_zone_ids
  provider = aws.network

  zone_id = each.value
  vpc_id  = aws_vpc.prod.id
}

resource "aws_route53_zone_association" "central" {
  for_each = local.central_endpoint_zone_ids

  zone_id = aws_route53_vpc_association_authorization.central[each.key].zone_id
  vpc_id  = aws_route53_vpc_association_authorization.central[each.key].vpc_id
}
