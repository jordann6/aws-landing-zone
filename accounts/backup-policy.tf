# F4: organization backup policy. Every resource in a target account tagged
# Backup=daily is backed up once a day at 05:00 UTC into the account's lz-org-backup
# vault, kept 30 days (the vault lock's maximum), using the lz-org-backup role. Both
# are created in the prod account by the backup/ root, so this stays off until that
# root is applied (enable_backup_policy).
#
# Attached to the Prod OU, not Workloads. Dev and Test sit under Workloads too, and
# neither has the vault or the role, so their jobs would only fail. Resources that
# the workload root already backs up by ARN (the RDS instance) should not also carry
# Backup=daily, or they are backed up twice.
#
# A backup policy changes nothing until a resource carries the tag, so unlike a deny
# it needs no staging attachment first.

resource "aws_organizations_policy" "backup" {
  count       = var.enable_backup_policy ? 1 : 0
  name        = "lz-daily-tagged-backup"
  description = "Daily backup of resources tagged Backup=daily into the lz-org-backup vault"
  type        = "BACKUP_POLICY"
  content     = file("${path.module}/policies/backup-policy.json")
}

resource "aws_organizations_policy_attachment" "prod_backup" {
  count     = var.enable_backup_policy ? 1 : 0
  policy_id = aws_organizations_policy.backup[0].id
  target_id = aws_organizations_organizational_unit.prod.id
}
