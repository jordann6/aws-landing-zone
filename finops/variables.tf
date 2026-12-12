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
