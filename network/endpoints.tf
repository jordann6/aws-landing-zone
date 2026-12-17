# Private connectivity to AWS services, so the registry, Secrets Manager, logging,
# and SSM are reached over private IPs with no internet path. SSM interface
# endpoints are what give Session Manager access with no bastion and no public SSH.

#
# Centralized pattern (ADR-0021). These endpoints are the shared set for every
# spoke. Their private DNS is switched off on the endpoint itself and published as
# our own private hosted zones, one per service name, which spokes associate with
# their VPCs. A spoke then resolves ssm.us-east-1.amazonaws.com to an ENI in this
# VPC and reaches it over the Transit Gateway, instead of paying for its own set.
# The hub VPC is associated with the same zones, so it resolves the same way.

locals {
  interface_endpoints = toset(var.endpoint_services)

  # The DNS name the AWS SDKs call, which differs from the service name for ECR.
  endpoint_dns_names = {
    for s in local.interface_endpoints :
    s => lookup({ "ecr.api" = "api.ecr", "ecr.dkr" = "dkr.ecr" }, s, s)
  }

  # Source ranges allowed to reach the endpoints: the hub and every spoke.
  endpoint_client_cidrs = concat([var.hub_cidr], var.endpoint_client_cidrs)
}

resource "aws_security_group" "endpoints" {
  name        = "hub-vpc-endpoints"
  description = "HTTPS from the hub VPC and the spokes to the interface endpoints"
  vpc_id      = aws_vpc.hub.id

  ingress {
    description = "HTTPS from the hub VPC and the spokes"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = local.endpoint_client_cidrs
  }

  egress {
    description = "HTTPS responses to the hub VPC and the spokes"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = local.endpoint_client_cidrs
  }

  tags = { Name = "hub-vpc-endpoints" }
}

resource "aws_vpc_endpoint" "interface" {
  for_each = local.interface_endpoints

  vpc_id              = aws_vpc.hub.id
  service_name        = "com.amazonaws.${var.region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.this["endpoints"].id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = !var.share_endpoint_dns # false hands DNS to the shared zones below

  tags = { Name = "hub-${each.value}" }
}

# S3 over a gateway endpoint (free), attached to the route tables that need it.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.hub.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.endpoints.id,
    aws_route_table.firewall.id,
  ]

  tags = { Name = "hub-s3" }
}

# Return path for spoke traffic. The endpoint subnet answers a spoke through the
# Transit Gateway; the request itself arrives on the local route, so it is not
# sent through the firewall (see ADR-0021 for that trade-off).
resource "aws_route" "endpoints_to_spokes" {
  count = var.share_endpoint_dns ? 1 : 0

  route_table_id         = aws_route_table.endpoints.id
  destination_cidr_block = "10.0.0.0/8"
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.hub]
}

# One private hosted zone per endpoint, named for the service DNS name.
resource "aws_route53_zone" "endpoint" {
  for_each = var.share_endpoint_dns ? local.interface_endpoints : toset([])

  name = "${local.endpoint_dns_names[each.value]}.${var.region}.amazonaws.com"

  vpc {
    vpc_id = aws_vpc.hub.id
  }

  # Spokes are associated from their own roots (workload/central-endpoints.tf),
  # so Terraform here must not strip the associations it does not own.
  lifecycle {
    ignore_changes = [vpc]
  }

  tags = { Name = "hub-${each.value}" }
}

# Apex and wildcard both point at the endpoint (ECR image pulls use a per-account
# hostname under dkr.ecr).
resource "aws_route53_record" "endpoint" {
  for_each = {
    for pair in setproduct(tolist(local.interface_endpoints), ["", "*."]) :
    "${pair[1]}${pair[0]}" => pair if var.share_endpoint_dns
  }

  zone_id = aws_route53_zone.endpoint[each.value[0]].zone_id
  name    = "${each.value[1]}${aws_route53_zone.endpoint[each.value[0]].name}"
  type    = "A"

  alias {
    name                   = aws_vpc_endpoint.interface[each.value[0]].dns_entry[0].dns_name
    zone_id                = aws_vpc_endpoint.interface[each.value[0]].dns_entry[0].hosted_zone_id
    evaluate_target_health = false
  }
}
