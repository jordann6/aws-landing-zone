# VPC IP Address Manager for the organization (S1b, ADR-0022).
#
# Shape: one IPAM in the network account (delegated administrator), a private-scope
# top-level pool holding the whole address plan, and one regional pool per
# operating region. The address plan was written before IPAM existed, so the pool
# CIDRs are the existing plan, not a new one. Nothing is re-addressed.
#
# Trusted access (ipam.amazonaws.com) is enabled in accounts/organization.tf,
# which applies before this root. Registering the administrator also creates the
# IPAM service-linked role in the organization.

resource "aws_vpc_ipam_organization_admin_account" "network" {
  delegated_admin_account_id = local.network_account_id
}

resource "aws_vpc_ipam" "org" {
  provider = aws.network

  description = "Landing zone organization IPAM"
  tier        = var.ipam_tier

  operating_regions {
    region_name = var.region
  }
  dynamic "operating_regions" {
    for_each = var.standby_region == var.region ? [] : [var.standby_region]
    content {
      region_name = operating_regions.value
    }
  }

  tags = { Name = "lz-ipam" }

  depends_on = [aws_vpc_ipam_organization_admin_account.network]
}

# Top level. No locale, so it spans regions and only hands space to the regional
# pools. Never shared to member accounts directly.
resource "aws_vpc_ipam_pool" "top" {
  provider = aws.network

  description    = "Organization address plan"
  address_family = "ipv4"
  ipam_scope_id  = aws_vpc_ipam.org.private_default_scope_id

  tags = { Name = "lz-top" }
}

resource "aws_vpc_ipam_pool_cidr" "top" {
  provider = aws.network
  for_each = toset(var.top_level_cidrs)

  ipam_pool_id = aws_vpc_ipam_pool.top.id
  cidr         = each.value
}

# Regional pools. auto_import brings existing VPCs whose CIDR fits the pool under
# management without changing them, so the plan stays the source of truth.
resource "aws_vpc_ipam_pool" "regional" {
  provider = aws.network
  for_each = var.regional_pool_cidrs

  description                       = "Address space for ${each.key}"
  address_family                    = "ipv4"
  ipam_scope_id                     = aws_vpc_ipam.org.private_default_scope_id
  source_ipam_pool_id               = aws_vpc_ipam_pool.top.id
  locale                            = each.key
  auto_import                       = true
  allocation_min_netmask_length     = var.allocation_min_netmask
  allocation_max_netmask_length     = var.allocation_max_netmask
  allocation_default_netmask_length = var.allocation_default_netmask

  tags = { Name = "lz-${each.key}" }

  # Regional pools carve from the top pool, so its CIDRs must exist first.
  depends_on = [aws_vpc_ipam_pool_cidr.top]
}

locals {
  regional_cidrs = merge([
    for region, cidrs in var.regional_pool_cidrs : {
      for c in cidrs : "${region}|${c}" => { region = region, cidr = c }
    }
  ]...)
}

resource "aws_vpc_ipam_pool_cidr" "regional" {
  provider = aws.network
  for_each = local.regional_cidrs

  ipam_pool_id = aws_vpc_ipam_pool.regional[each.value.region].id
  cidr         = each.value.cidr
}
