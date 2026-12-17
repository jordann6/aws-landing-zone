variable "region" {
  description = "Home region. IPAM is created here and this region is always an operating region."
  type        = string
  default     = "us-east-1"
}

variable "standby_region" {
  description = "Second operating region. Must match standby_region in the accounts root SCP exception and secondary_region in standby/."
  type        = string
  default     = "us-west-2"
}

variable "owner" {
  description = "Owner tag applied via provider default_tags"
  type        = string
  default     = "jordan"
}

variable "cost_center" {
  description = "CostCenter allocation tag (cc-NNNN)"
  type        = string
  default     = "cc-0001"
}

variable "ipam_tier" {
  description = "free or advanced. Organization integration and cross-account pool sharing need advanced, which bills per active IP (see ADR-0022)."
  type        = string
  default     = "advanced"

  validation {
    condition     = contains(["free", "advanced"], var.ipam_tier)
    error_message = "ipam_tier must be free or advanced."
  }
}

variable "regional_pool_cidrs" {
  description = <<-EOT
    CIDRs provisioned into each regional pool, keyed by region name. They are
    chosen so every address already in use (docs/multicloud-networking-design.md,
    network/, workload/, standby/) lands in its own region's pool unchanged.
    Each must sit inside a top_level_cidrs entry and no two pools may overlap.
  EOT
  type        = map(list(string))
  default = {
    # Hub 10.0, dev 10.1, test 10.2, prod 10.3, sandbox 10.4, growth 10.5-10.7,
    # plus the standby primary VPC (10.10/16).
    "us-east-1" = ["10.0.0.0/13", "10.10.0.0/16"]
    # 10.12-10.15 for new west-region spokes, plus the standby secondary VPC
    # (10.20/16). 10.8/15 and 10.11/16 stay unallocated in the top-level pool.
    "us-west-2" = ["10.12.0.0/14", "10.20.0.0/16"]
  }
}

variable "top_level_cidrs" {
  description = "CIDRs provisioned into the organization top-level pool. 10.0.0.0/12 is the summary ADR-0006 commits the on-prem side to. 10.20.0.0/16 is the standby secondary VPC, which sits outside it (ADR-0022, overlap 1)."
  type        = list(string)
  default     = ["10.0.0.0/12", "10.20.0.0/16"]
}

variable "allocation_min_netmask" {
  description = "Smallest allocation (largest prefix length) a member account can request from a regional pool"
  type        = number
  default     = 24
}

variable "allocation_max_netmask" {
  description = "Largest allocation (shortest prefix length) a member account can request from a regional pool"
  type        = number
  default     = 16
}

variable "allocation_default_netmask" {
  description = "Netmask used when a VPC asks a regional pool for space without naming a size. Matches the /16 tiers in the address plan."
  type        = number
  default     = 16
}
