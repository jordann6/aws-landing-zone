output "vault_name" {
  value = aws_backup_vault.this.name
}

output "vault_arn" {
  value = aws_backup_vault.this.arn
}

output "role_name" {
  value = aws_iam_role.backup.name
}

output "role_arn" {
  value = aws_iam_role.backup.arn
}
