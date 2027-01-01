# Share the regional pools to the whole organization over RAM so any member account
# can create a VPC from them (ipv4_ipam_pool_id) without owning IPAM. The top-level
# pool is not shared, so nobody can draw from the summary directly. The persistent
# RAM organization sharing is already on (accounts/ram.tf), so the share needs no
# invitation and no principal accepts anything.

resource "aws_ram_resource_share" "pools" {
  provider = aws.network

  name                      = "lz-ipam-regional-pools"
  allow_external_principals = false
  tags                      = { Name = "lz-ipam-regional-pools" }
}

resource "aws_ram_resource_association" "pools" {
  provider = aws.network
  for_each = aws_vpc_ipam_pool.regional

  resource_arn       = each.value.arn
  resource_share_arn = aws_ram_resource_share.pools.arn
}

resource "aws_ram_principal_association" "org" {
  provider = aws.network

  principal          = local.org_arn
  resource_share_arn = aws_ram_resource_share.pools.arn
}
