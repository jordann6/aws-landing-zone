variable "region" {
  type    = string
  default = "us-east-1"
}

variable "owner" {
  type    = string
  default = "jordan"
}

variable "cost_center" {
  type    = string
  default = "cc-0001"
}

variable "min_retention_days" {
  description = "Vault Lock minimum retention, the floor no recovery point can go below"
  type        = number
  default     = 7
}

variable "max_retention_days" {
  description = "Vault Lock maximum retention"
  type        = number
  default     = 30
}

variable "lock_changeable_days" {
  description = "Compliance mode grace period in days. Until it ends the lock can be removed; after it, a recovery point cannot be deleted before its retention runs out and the vault cannot be deleted while it holds any. Finish proofs and teardown inside this window."
  type        = number
  default     = 3
}
