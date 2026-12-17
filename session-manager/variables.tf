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

variable "log_retention_days" {
  description = "CloudWatch Logs retention for session transcripts, same 30 days as the other operational log groups"
  type        = number
  default     = 30
}

variable "bucket_expiration_days" {
  description = "Days before a session log object in S3 expires. The bucket is the long record, the log group is the searchable recent window."
  type        = number
  default     = 365
}

variable "idle_session_timeout_minutes" {
  description = "Minutes of no input before Session Manager ends the session (1 to 60)"
  type        = number
  default     = 15

  validation {
    condition     = var.idle_session_timeout_minutes >= 1 && var.idle_session_timeout_minutes <= 60
    error_message = "Session Manager accepts an idle timeout from 1 to 60 minutes."
  }
}

variable "max_session_duration_minutes" {
  description = "Hard cap on one session, in minutes (1 to 1440)"
  type        = number
  default     = 60

  validation {
    condition     = var.max_session_duration_minutes >= 1 && var.max_session_duration_minutes <= 1440
    error_message = "Session Manager accepts a maximum session duration from 1 to 1440 minutes."
  }
}

variable "run_as_default_user" {
  description = "OS user every Linux session runs as. Empty leaves run-as off, which keeps the agent default (ssm-user). Set it only when the user exists in the golden image, otherwise every session fails to start."
  type        = string
  default     = ""
}

variable "encrypt_session_data_with_kms" {
  description = "Also encrypt the session channel with the CMK. Needs a kms interface endpoint in the VPC, which the workload root does not have yet, so it is off by default."
  type        = bool
  default     = false
}
