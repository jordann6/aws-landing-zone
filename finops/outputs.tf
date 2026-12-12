output "finops_account_id" {
  value = local.finops_account_id
}

output "cur_bucket" {
  description = "Where Data Exports delivers CUR 2.0 Parquet"
  value       = aws_s3_bucket.cur.id
}

output "cur_export_arn" {
  value = aws_bcmdataexports_export.cur.arn
}

output "athena_workgroup" {
  value = aws_athena_workgroup.finops.name
}

output "glue_database" {
  value = aws_glue_catalog_database.finops.name
}

output "cur_table" {
  description = "Fully qualified table for the dashboard's Athena ingester (F3)"
  value       = "${aws_glue_catalog_database.finops.name}.${aws_glue_catalog_table.cur.name}"
}

output "cost_category" {
  value = aws_ce_cost_category.cost_center.name
}

output "sandbox_budget_action_id" {
  value = aws_budgets_budget_action.sandbox_over_budget.action_id
}

output "dashboard_deploy_role_arn" {
  description = "Role the dashboard repo's finops environment assumes (set as AWS_ROLE_ARN there)"
  value       = aws_iam_role.dashboard_deploy.arn
}

output "dashboard_state_bucket" {
  value = aws_s3_bucket.dashboard_state.id
}

output "dashboard_runtime_boundary_arn" {
  value = aws_iam_policy.dashboard_runtime_boundary.arn
}
