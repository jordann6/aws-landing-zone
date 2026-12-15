output "session_bucket" {
  value = aws_s3_bucket.sessions.id
}

output "session_log_group" {
  value = aws_cloudwatch_log_group.sessions.name
}

output "session_key_arn" {
  value = aws_kms_key.sessions.arn
}

output "instance_policy_arn" {
  description = "Attach to instance roles that should write session logs. compute/ takes it as session_logging_policy_arn."
  value       = aws_iam_policy.instance.arn
}
