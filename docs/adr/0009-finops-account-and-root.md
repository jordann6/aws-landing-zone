# ADR-0009: FinOps in its own account and its own root

- **Status:** accepted (CUR and query layer); budget action section added with F2b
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
