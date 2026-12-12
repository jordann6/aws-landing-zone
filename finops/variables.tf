variable "region" {
  description = "Home region. Data Exports and the CUR bucket both live here."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Owner tag applied via provider default_tags"
  type        = string
  default     = "jordan"
}

variable "cost_center" {
  description = "CostCenter allocation tag (format cc-NNNN, enforced by the FinOps policy)"
  type        = string
  default     = "cc-0001"
}

variable "export_name" {
  description = "Name of the CUR 2.0 export. It is part of the S3 path the Glue table reads, so changing it moves the data."
  type        = string
  default     = "lz-cur2"
}

variable "athena_bytes_scanned_cutoff" {
  description = "Per-query scan limit for the finops workgroup, in bytes. Stops a runaway SELECT * before it bills."
  type        = number
  default     = 10737418240 # 10 GiB
}

variable "athena_results_retention_days" {
  description = "Days to keep Athena query results before they expire"
  type        = number
  default     = 30
}

# ---- F2b: budgets, cost category, budget action ------------------------------

variable "budget_notification_email" {
  description = "Email that receives per-account, per-CostCenter and budget-action alerts. Set in terraform.tfvars (gitignored) and the FINOPS_TFVARS secret."
  type        = string
  sensitive   = true
}

variable "account_budget_default" {
  description = "Monthly USD budget for any member account without an entry in account_budget_limits"
  type        = string
  default     = "10"
}

variable "account_budget_limits" {
  description = "Per-account monthly USD budgets, keyed by account name. The sandbox entry is also the threshold the over-budget budget action fires on."
  type        = map(string)
  default = {
    prod     = "40"
    security = "20"
    network  = "15"
    sandbox  = "5"
  }
}

variable "cost_center_budget_limits" {
  description = "Monthly USD budget per CostCenter value of the cost-center cost category. A cost center with no entry gets account_budget_default."
  type        = map(string)
  default = {
    "cc-0001" = "40"
    "cc-0002" = "50"
    "cc-0003" = "5"
  }
}

variable "unallocated_budget_limit" {
  description = "Monthly USD budget on spend the cost category cannot attribute to any CostCenter. Small on purpose: any real amount there is an attribution gap."
  type        = string
  default     = "1"
}

variable "cost_allocation_tags" {
  description = "User-defined tag keys activated as cost allocation tags: the tag dictionary in accounts/policies/tag-policy.json"
  type        = list(string)
  default     = ["CostCenter", "Project", "Owner", "Environment", "ManagedBy"]
}
