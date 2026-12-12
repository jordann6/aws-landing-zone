# ADR-0009: FinOps in its own account and its own root

- **Status:** accepted (CUR and query layer, F2a; allocation, budgets and budget action, F2b)
- **Date:** 2026-12-12

## Context

Cost visibility stopped at the management account. `terraform/budgets.tf` holds
one org-wide budget and a service anomaly monitor, and the dashboard repo reads
Cost Explorer from a single account. There was no line-item data, so there was
no way to answer "what did the prod EKS cluster cost last week" or "how much
spend carries no CostCenter tag".

CUR 2.0 through AWS Data Exports is the line-item source. Three constraints
shaped where it lives:

- **Only the payer defines an org-wide export.** The export has to be created in
  the management account.
- **Cost data should not need a management login.** Analysts, the dashboard and
  Athena should read from an account that holds nothing else of consequence.
  Data Exports has supported cross-account delivery since April 2026, so the
  bucket can live outside management.
- **Cross-account delivery needs a newer provider.** `s3_bucket_owner` on
  `aws_bcmdataexports_export` arrived in AWS provider 6.71.0. Every other root
  pins `~> 5.0`, and moving all of them to 6.x is its own migration.

## Decision

- **A `finops` member account** in the Infrastructure OU (F1, PR #65), tagged
  cc-0001 like the rest of the platform.
- **A `finops/` Terraform root** on provider `~> 6.71`, with its own state key
  in the dedicated backend (ADR-0003). Its default provider is management, for
  the export; an alias assumes into finops for everything else. It is applied
  by `apply-governance.yml` after the governance root, through the same
  `org-apply` gate, and its second plan must come back empty.
- **CUR 2.0 export**, daily granularity, resource IDs included, Parquet,
  `OVERWRITE_REPORT`. One column map in `finops/cur.tf` drives both the export
  SQL and the Glue table schema, so they cannot drift.
- **Bucket policy** is the documented one: `bcm-data-exports.amazonaws.com` may
  `s3:PutObject` only, conditioned on the management account as
  `aws:SourceAccount` and its exports as `aws:SourceArn`. The service can never
  read or delete. Bucket owner enforced, so delivered objects belong to finops.
- **Athena over Glue with partition projection** on the billing period, not a
  crawler. A new month is queryable as soon as its first file lands, and
  nothing bills per crawl. The workgroup enforces its result location and
  encryption and cancels any query scanning more than 10 GiB.
- **CI roles in finops** come from the bootstrap `member-ci-roles` module like
  every other member. The management roles gained only the Data Exports
  actions: read on `gha-plan`, and on `gha-apply` `bcm-data-exports:*` scoped to
  the CUR table and exports plus `cur:PutReportDefinition`.

## Deviation from the plan: the CUR bucket is SSE-S3

The plan called for a customer managed KMS key on the CUR bucket. The Data
Exports documentation says exports are delivered with SSE-S3, and that SSE-KMS
"must be triggered after the export has been delivered". It documents no key
policy grant for the service. A KMS default on the bucket would risk silent
delivery failures for no gain, since anyone who can read the bucket in finops is
already trusted with the data. So:

- The CUR bucket uses SSE-S3, with the Checkov skip stating why.
- The customer managed key protects the Athena results bucket instead, which is
  where the answers people actually pull end up.

## Consequences

- The first delivery can take up to 24 hours. AWS does not backfill months
  before the export existed, so the projection range starts at 2026-12.
- EKS split cost allocation is off in the export. Turning it on is a Billing
  preference with no API; once it is on, flip
  `INCLUDE_SPLIT_COST_ALLOCATION_DATA` and add the `split_line_item_*` columns.
- Two provider majors now run in one repo. The finops root is the place to learn
  the 6.x changes before the rest migrate.
- The finops account counts against the org quota, which is 20, so this costs no
  headroom that matters.

## F2b: allocation, budgets and the Sandbox budget action

### Tag dictionary

The tag policy now defines exactly the five keys every provider `default_tags`
block sets (CostCenter, Project, Owner, Environment, ManagedBy). Project is the
workload tag. DataClassification is dropped, because no resource set it and no
control read it. CostCenter and Project are enforced on EC2 instances and
volumes, S3 buckets, EKS clusters, load balancers, target groups and Lambda
functions. RDS is not on the list because tag policies have no enforcement mode
for `rds:db` or `rds:cluster`.

Enforcement rejects the wrong capitalization of an enforced key. It does not
reject a resource created without the key. Missing keys are caught at PR time
by the platform-guardrails TAG rules and attributed after the fact by the
cost category's account fallback. TAGPOL-1 keeps the policy and the dictionary
equal.

### Cost visibility

- The five dictionary keys are active cost allocation tags.
- The `cost-center` cost category assigns spend by the resource's CostCenter tag
  first, then by the account's cost center from the vending map, then to
  `unallocated`. It uses explicit per-value rules rather than an inherited-value
  rule, because the docs do not say whether untagged cost falls through an
  inherited rule. With explicit rules the order is defined, and a mistyped tag
  value lands on the account's cost center instead of creating a new one.

### Budgets

- One budget per vended member account, built from the accounts/ output, so a
  new account is budgeted with no finops change.
- One budget per cost center, filtered on the cost category.
- A $1 budget on `unallocated`, which should never fire.
- `org-monthly-cost` and the service anomaly monitor stay in `terraform/budgets.tf`.

### The Sandbox budget action

At 100% of actual Sandbox spend, AWS Budgets attaches `sandbox-over-budget` to
the sandbox account with automatic approval. The SCP denies new spend (launches,
starts, NAT gateways, clusters, databases, endpoints and similar) and leaves
stop, terminate and delete allowed, so the remedy is never blocked. The
Identity Center break-glass persona is exempt. SCP-4 fails CI if an edit drops
either property.

- **Sandbox only.** It is the one account where blocking new resources at the
  limit is always correct. The same action on prod would be an outage, so prod
  gets an alert and a human.
- **The account is the target, not the OU.** The Sandbox OU carries 4 of its 5
  SCPs. ORG-4 cannot see an attachment that Budgets makes at runtime, so
  targeting the OU would spend the last slot invisibly, and a later fifth SCP on
  the OU would make the action fail exactly when it fires. The account carries
  only FullAWSAccess.
- **The execution role** (`lz-budget-sandbox-action`) trusts `budgets.amazonaws.com`
  with SourceAccount and SourceArn conditions. Its only permissions are
  `organizations:AttachPolicy` and `DetachPolicy` on that one SCP and that one
  account.
- **Terraform does not own the attachment.** An attachment resource would fight
  the budget action, so the SCP is staged unattached, and the policy self-test
  expects that one ORG-5 warning by name.

The instance-type allowlist for Sandbox is a statement in `require-imdsv2`
pinned to the sandbox account, so it takes no SCP slot. `StartInstances` is
covered as well as `RunInstances`, so resizing a stopped instance does not
get around it.

### Optimization

Compute Optimizer and Cost Optimization Hub are opted in org-wide from
management, with finops as the delegated administrator for both. Trusted
access is enabled in `accounts/organization.tf` first so the opt-in does not
read as drift there.

### Dashboard deploy identity (F3)

The cost dashboard's landing zone mode lives in its own repository and deploys
into finops through its own pipeline, so this root only provides the
identity. `finops/dashboard.tf` creates a state bucket, the account's GitHub
OIDC provider, and one deploy role trusted only by the repository's `finops`
environment (which accepts `main` only). The role can create IAM roles only
under the `lz-cost-dashboard-` prefix and only with a permissions boundary
attached. The boundary holds the runtime services the Lambdas use and no `iam:*`
or `organizations:*`, so the pipeline cannot mint an identity more powerful than
the dashboard itself. It may attach only the basic Lambda logging policy.

### Not done, on purpose

- **No Savings Plans or Reserved Instances.** Nothing here runs steady state.
  Every billable layer is deploy, demo, destroy, so a commitment would be paid
  for idle hours.
- **COST09 and COST10.** Supply is matched to demand by teardown rather than
  scaling policies, which covers COST09 for this estate. COST10 (evaluating new
  services) is the Compute Optimizer and Cost Optimization Hub feed above,
  reviewed when a layer is redeployed.
