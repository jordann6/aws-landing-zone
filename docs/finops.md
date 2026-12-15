# FinOps

How cost is seen, allocated, limited and trimmed in this landing zone. The
decisions and their reasons are in [ADR-0009](adr/0009-finops-account-and-root.md).
This page is the map of what exists and where it lives.

## Where things live

| Piece | Location | Account |
| --- | --- | --- |
| CUR 2.0 export, Athena, Glue, cost category, budgets, optimization | `finops/` root | finops (export defined from management) |
| Org budget and service anomaly monitor | `terraform/budgets.tf` | management |
| Sandbox over-budget SCP and instance-type allowlist | `accounts/` | management, targets sandbox |
| Unused-resource finder | `remediation/waste.tf` | prod |
| Dashboard deploy identity | `finops/dashboard.tf` | finops |
| Cost dashboard application and its pipeline | separate repository, aws-cost-intelligence-dashboard | finops |

## The finops account

A dedicated member account in the Infrastructure OU holds cost data so that
analysts, the dashboard and Athena never need a management login. It has its own
Terraform root on AWS provider 6.x, its own state key in the dedicated backend,
and is applied by `apply-governance.yml` after the governance root through the
same gated apply. A second plan must come back empty.

## Line-item data (CUR)

- A CUR 2.0 export through Data Exports, daily, Parquet, resource IDs included,
  delivered cross-account into a bucket in finops. The service can only put
  objects, never read or delete.
- Athena over Glue with partition projection on the billing period, no crawler.
  The workgroup enforces its result location and encryption and cancels any
  query that scans more than 10 GiB. Results are protected by a customer managed
  key.
- The export was reconciled against Cost Explorer. Athena matched Cost Explorer
  for every one of the first 15 days of data.
- EKS split cost allocation is still off. It is a Billing preference with no API.

## Allocation

- The tag dictionary is five keys, CostCenter, Project, Owner, Environment and
  ManagedBy, all active as cost allocation tags. CostCenter and Project are
  enforced on a defined list of resource types by the tag policy.
- The `cost-center` cost category assigns spend by the resource tag first, then
  by the account's cost center from the vending map, then to `unallocated`.
- One budget per vended member account, one per cost center, and a 1 dollar
  budget on `unallocated` that should never fire.

## Limits

- **Sandbox budget action.** At 100 percent of actual Sandbox spend, AWS Budgets
  attaches the `sandbox-over-budget` SCP to the sandbox account. It denies new
  spend and still allows stop, terminate and delete. The break-glass persona is
  exempt. The target is the account and not the OU, so the action never takes
  the last SCP slot on the Sandbox OU unseen. Prod gets an alert and a human, not
  an automatic block.
- **Instance size allowlist.** Sandbox allows only small instance types, on both
  RunInstances and StartInstances. A large type was denied and a small type
  passed the permission check in a dry run.
- Budget action attach and detach under real over-budget spend is not recorded
  in this repo, so this page does not claim it.

## Waste and hygiene

- **Unused-resource finder.** A weekly Lambda in prod reports unattached volumes
  older than 7 days, idle Elastic IPs, snapshots older than 90 days that back no
  image or recovery point, and instances stopped for more than 14 days. It
  writes to the log, to CloudWatch metrics in the Remediation namespace and to
  the alerts topic with a rough monthly cost. Anything tagged
  `CostHygiene=keep` is skipped. It is report only, the role holds five Describe
  calls and no delete, release, stop or modify action, and a test fails if the
  source ever contains one.
- **Log group retention rule.** `CW_LOGGROUP_RETENTION_PERIOD_CHECK` in the CIS
  baseline conformance pack at 30 days. It evaluates the security account only
  until the pack becomes an organization pack.
- **Optimization.** Compute Optimizer and Cost Optimization Hub are opted in
  org-wide with finops as delegated administrator.

## Cost dashboard

The dashboard has a landing zone mode that reads CUR through Athena in finops.
This repo only provides the identity, a state bucket, the account's GitHub OIDC
provider and one deploy role trusted by the repository's `finops` environment on
`main`. The role can create IAM roles only under the `lz-cost-dashboard-` prefix
and only with a permissions boundary that holds no `iam:*` or `organizations:*`.

- A tag key casing bug in the dashboard's CUR queries was fixed and deployed.
- **Anomaly floor.** The analyzer reported anomalies worth 0.00 dollars. A
  `MIN_ANOMALY_USD` environment variable now sets a minimum dollar amount, default
  1.00, and anything below it is not reported. It shipped in the dashboard
  repository through two merged pull requests and the deploy workflow succeeded.

## Not done, on purpose

No Savings Plans or Reserved Instances, since every billable layer is deploy,
demo, destroy. See ADR-0009 for COST09 and COST10.

## Rough run rate

December 1 to 15 came to about 58 dollars, 36.58 of it on one day (December 6)
when a live multi-cluster session ran. Steady state is about 30 to 35 dollars a month.
