variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "org_email_domain" {
  description = "Email address base for member accounts (uses + aliases)"
  type        = string
  sensitive   = true
}

variable "allowed_regions" {
  description = "Regions permitted by the region-lockdown SCP"
  type        = list(string)
  default     = ["us-east-1"]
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

variable "full_account_set" {
  description = "Create dev/test/prod/network/shared-services member accounts. Set false when the org has no account headroom; only security/log-archive/sandbox are created."
  type        = bool
  default     = true
}

variable "deployments_account_enabled" {
  description = "Vend the dedicated cicd account into the Deployments OU. Off: pipelines run in GitHub Actions over OIDC."
  type        = bool
  default     = false
}

variable "enable_tag_policy" {
  description = "Attach the organization tag policy. Requires the TAG_POLICY type enabled on the org."
  type        = bool
  default     = true
}

variable "workloads_allowed_images_state" {
  description = "Allowed AMIs mode for the Workloads OU declarative policy. audit_mode reports ImageAllowed without blocking (the rollout ran it first and proved the EKS node and AL2023 images allowed in prod)."
  type        = string
  default     = "enabled"

  validation {
    condition     = contains(["audit_mode", "enabled"], var.workloads_allowed_images_state)
    error_message = "workloads_allowed_images_state must be audit_mode or enabled."
  }
}

variable "sandbox_instance_types" {
  description = "EC2 instance types the sandbox accounts may launch or start (ec2:InstanceType patterns). Anything else is denied by SandboxInstanceTypeAllowlist in require-imdsv2. StartInstances is covered too, so resizing a stopped instance does not get around it."
  type        = list(string)
  default = [
    "t3.nano", "t3.micro", "t3.small", "t3.medium",
    "t3a.nano", "t3a.micro", "t3a.small", "t3a.medium",
    "t4g.nano", "t4g.micro", "t4g.small", "t4g.medium",
  ]
}

variable "standby_region" {
  description = "DR region opened for the prod account only (Phase D warm standby). Empty keeps the lockdown at allowed_regions everywhere"
  type        = string
  default     = ""
}

variable "enable_backup_policy" {
  description = "Attach the organization backup policy to the Prod OU. Leave false until the backup/ root has created the lz-org-backup vault and role in the prod account, because the policy points at both by name."
  type        = bool
  default     = true
}

variable "enable_health_org_view" {
  description = "Turn on AWS Health organizational view (trusted access) and delegate it to the security account. The Health organizational view APIs need a Business or Enterprise support plan on the management account, so this stays false on a Basic plan (ADR-0025)."
  type        = bool
  default     = false
}
