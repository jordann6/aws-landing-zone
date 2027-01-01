output "ipam_id" {
  description = "The organization IPAM"
  value       = aws_vpc_ipam.org.id
}

output "top_pool_id" {
  description = "Top-level pool, not shared"
  value       = aws_vpc_ipam_pool.top.id
}

output "regional_pool_ids" {
  description = "Regional pool IDs by region, for ipv4_ipam_pool_id on new VPCs"
  value       = { for r, p in aws_vpc_ipam_pool.regional : r => p.id }
}
