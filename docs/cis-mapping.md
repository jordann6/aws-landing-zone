# CIS AWS Foundations Benchmark mapping

How this landing zone implements the CIS AWS Foundations Benchmark v3.0.0, by
control, pointing at the exact Terraform resource or policy that satisfies it.
Every row was checked against the Terraform, SCP JSON and ADRs in this repo
before it was written. Each row carries a status of Met, Partial, Not met or
N/A (demo). Rows marked "N/A (demo)" are out of scope for a deploy/demo/destroy
portfolio account and are called out rather than faked. Gaps are listed as gaps.

Security Hub's CIS standard provides the live scored view, and this table is the
design-time intent behind that score. The v3.0.0 standard is enabled org-wide by
the central configuration policy `aws_securityhub_configuration_policy.baseline`
(`detective.tf`, ADR-0012), together with v1.4.0 and Foundational Security Best
Practices. v1.4.0 stays on only until the 3.0.0 scores are visible, then it is
retired in its own change. This document does not quote a live score, because
none was read when it was written.

Numbering follows v3.0.0, which moved several controls from the v1.4.0 table
this document used before. Notably S3 deny-HTTP is now 2.1.1, S3 Block Public
Access is 2.1.4, the Security Hub control is 4.16, the metric filters are 4.1 to
4.15, and IMDSv2 is a new control, 5.6. The control titles below are paraphrased
from memory of the benchmark, so check each number against the CIS PDF before
quoting it externally.

## 1. Identity and Access Management

| CIS | Control | Status | Implemented by |
|---|---|---|---|
| 1.1 | Maintain current contact details | N/A (demo) | Account metadata, not IaC |
| 1.2 | Security contact registered | Not met | No `aws_account_alternate_contact` resource exists in the repo. A one-time manual or Terraform addition per account |
| 1.3 | Security questions registered | N/A (demo) | Manual root-account step, not IaC |
| 1.4 | No root access keys | Partial | `root-hardening.tf` alarms on any root use; key removal is a documented one-time action. `deny-root-user` blocks root actions in member accounts |
| 1.5 | MFA on root | Partial | Manual one-time action, documented in `access-model.md`; the root-activity alarm proves it stays unused |
| 1.6 | Hardware MFA on root | Partial | Same as 1.5 |
| 1.7 | Eliminate use of root for daily tasks | Met | `deny-root-user` SCP (`accounts/policies/deny-root-user.json`) at the org root blocks root actions in every member account, and `aws_cloudwatch_event_rule.root_activity` alerts on any root use in the management account, which no SCP binds |
| 1.8 | Password policy minimum length 14 | Met | `aws_iam_account_password_policy.strict` in the management account |
| 1.9 | Password reuse prevention | Met | `aws_iam_account_password_policy.strict` (24) |
| 1.10 | MFA for all console users | Partial | Humans have no IAM users and federate through Identity Center (`identity.tf`). The one automation user, `terraform-user`, has no console login and no MFA. Member accounts have no password policy of their own, which only matters if an IAM user is ever created there |
| 1.11 | No access keys at initial user setup | Met | No `aws_iam_user` or `aws_iam_access_key` resources exist anywhere in the repo |
| 1.12 | No credentials unused for 45 days | Not met | `terraform-user` has one active access key created 2025-02-13, and it is not rotated or retired yet. Humans use short-lived Identity Center sessions (`session_duration`). Retiring the key and user is open and scheduled |
| 1.13 | One active key per user | Met | `terraform-user` has one key |
| 1.14 | Rotate access keys every 90 days | Not met | Same key as 1.12, older than 90 days |
| 1.15 | Permissions through groups, not user policies | Met | No IAM users carry policies. Human access is Identity Center groups mapped to permission sets |
| 1.16 | No full "*:*" policies attached | Partial | `platform-eng` and `junior-eng` are capped by permissions boundaries (`aws_ssoadmin_permissions_boundary_attachment`). The `admin` persona deliberately attaches the AWS managed `AdministratorAccess` with no boundary, for platform owners, with a one hour session. The benchmark check looks at customer managed policies, and this repo defines none with `*:*`, so the finding stays clean while the admin persona is still full admin |
| 1.17 | Support role to manage incidents with AWS Support | Not met | No role with `AWSSupportAccess` exists. Open |
| 1.18 | Instance roles used for EC2 access to AWS | Met | Pods use IRSA (`irsa.tf`) rather than static keys, and the repo defines no IAM users or access keys for workloads, so instance and pod roles are the only credential path defined here |
| 1.19 | Expired SSL/TLS certificates removed | Met | No `aws_iam_server_certificate`. The only certificate is an ACM certificate for the ingress name (`network/ingress.tf`), which ACM renews |
| 1.20 | IAM Access Analyzer enabled | Partial | `aws_accessanalyzer_analyzer.org` (type `ORGANIZATION`) in the security account, administered through a delegated administrator (`detective.tf`), protected by `DenyDisablingAccessAnalyzer`. The benchmark check is per region, and the analyzer is in the one region this zone uses. A lab test showed it did not flag a role trusting an AWS account, so coverage is real but not proven for every external access case |
| 1.21 | IAM users managed centrally | Met | Identity Center is the human identity path (`identity.tf`); there are no member-account IAM users |

## 2. Storage

| CIS | Control | Status | Implemented by |
|---|---|---|---|
| 2.1.1 | S3 buckets deny HTTP requests | Met | `DenyInsecureTransport` statement in the trail (`logging.tf`), config (`config.tf`), WAF log (`waf-logs.tf`), backup-verify, finops, and state backend bucket policies. A bucket without that statement is a gap, and this table does not claim every bucket in every account has one |
| 2.1.2 | MFA delete on S3 | N/A (demo) | MFA delete can only be set by the root user through the API, so it is not an IaC control. Object Lock on the trail bucket covers the intent for logs |
| 2.1.3 | Data discovery for sensitive data in S3 | Partial | Macie is delegated to the security account with org auto-enable (`aws_macie2_organization_configuration.this`, `detective.tf`). A lab test found that a Macie finding did not reach Security Hub, which is under investigation |
| 2.1.4 | S3 Block Public Access on | Met | Account level, set once for every account (and every new account) by the `block-public-access-all` organization S3 policy (`accounts/s3-block-public-access.tf`, ADR-0013), proven by a denied public bucket policy in the sandbox account. Bucket level, `aws_s3_bucket_public_access_block` on the trail, config and WAF log buckets. The `deny-public-s3` SCP stops anyone but the break-glass role from changing it |
| 2.2.1 | EBS encryption by default | Met | `require-encrypted-ebs` SCP (Sandbox, Workloads), Workloads declarative policy, default CMK (`workload/compute-defaults.tf`). Not attached to every OU, see the SCP table below |
| 2.3.1 | RDS encrypted at rest | Met | `aws_db_instance.prod` (`storage_encrypted`, `kms_key_id`) |
| 2.3.2 | RDS automatic minor version upgrade | Met | `auto_minor_version_upgrade = true` in `workload/rds.tf` |
| 2.3.3 | RDS not publicly accessible | Met | `aws_db_instance.prod` (`publicly_accessible = false`), private subnets |
| 2.4.1 | EFS encrypted at rest | N/A (demo) | No EFS file system is defined in the repo |

## 3. Logging

| CIS | Control | Status | Implemented by |
|---|---|---|---|
| 3.1 | CloudTrail enabled in all regions | Met | `aws_cloudtrail.org` (`is_multi_region_trail`, `is_organization_trail`) |
| 3.2 | CloudTrail log file validation | Met | `aws_cloudtrail.org` (`enable_log_file_validation`); tampering denied org-wide by the `DenyCloudTrailTampering` statement in the root `deny-disable-detective` SCP, plus Object Lock on the bucket |
| 3.3 | CloudTrail bucket not public | Met | `aws_s3_bucket_public_access_block.trail`, the org S3 Block Public Access policy, and the `deny-public-s3` SCP (root) |
| 3.4 | CloudTrail integrated with CloudWatch Logs | Not met | Deferred on purpose and skipped in the Checkov comment on `aws_cloudtrail.org`. Detection runs through GuardDuty and Security Hub instead |
| 3.5 | AWS Config enabled | Partial | Every account records. The security account records all supported types (`config.tf`). The other member accounts get a recorder from a service-managed StackSet that auto-deploys to new accounts in the target OUs, and the management account has its own (`config-org.tf`). Those recorders are limited to security groups, instances, load balancers, web ACLs and buckets to keep the standing cost near zero, so they are not the all-resource-types, including global resources, recorder the benchmark asks for. A production rollout records all supported types. An organization aggregator in the security account reports all nine accounts |
| 3.6 | CloudTrail bucket access logging | N/A (demo) | Access logging a log bucket is recursive, and no `aws_s3_bucket_logging` is configured. Object-level activity on the bucket is visible to the org trail only if data events are on, see 3.10 |
| 3.7 | CloudTrail logs encrypted with KMS | Met | `aws_cloudtrail.org` (`kms_key_id` = `aws_kms_key.logging`) |
| 3.8 | KMS key rotation | Met | `enable_key_rotation = true` on the logging, alerts, state backend, backup and finops keys |
| 3.9 | VPC flow logging | Met | `aws_flow_log.hub` in the network root and `aws_flow_log.prod` in the workload root. Other VPCs, such as the standby region, are not covered by this claim |
| 3.10 | Object-level write logging for S3 | Not met | The org trail defines no event selectors, so S3 data events are not recorded in CloudTrail. GuardDuty S3 protection (`S3_DATA_EVENTS`) analyses them, which covers detection but not the audit record |
| 3.11 | Object-level read logging for S3 | Not met | Same as 3.10 |

## 4. Monitoring

| CIS | Control | Status | Implemented by |
|---|---|---|---|
| 4.1 to 4.15 | CloudWatch metric filters and alarms (unauthorized API calls, console sign-in without MFA, root use, IAM policy changes, CloudTrail, Config, security group, NACL, gateway, route table and VPC changes, KMS key disabling, bucket policy changes, Organizations changes) | Not met | These controls require a CloudTrail to CloudWatch Logs integration (3.4), and there are no `aws_cloudwatch_log_metric_filter` resources. The one exception is the root-use intent, covered by an EventBridge rule rather than a metric filter, `aws_cloudwatch_event_rule.root_activity` to SNS (4.3). The Security Hub CIS findings for the rest will read as failed until the integration exists |
| 4.16 | Security Hub enabled | Met | Security Hub is delegated to the security account with central configuration (`detective.tf`, ADR-0012) and associated with the org root, so every account, including later ones, is covered. `deny-disable-detective` blocks `DisableSecurityHub` and `BatchDisableStandards` |
| Beyond CIS | Org-wide threat detection | Met | GuardDuty delegated to the security account with org auto-enable and the protection plans in `detective.tf` |

## 5. Networking

| CIS | Control | Status | Implemented by |
|---|---|---|---|
| 5.1 | No NACL ingress to admin ports from 0.0.0.0/0 | Met | The only NACL defined, `aws_network_acl.data` (`workload/segmentation.tf`), allows the database port from the app tier only. The default NACLs are not modified, so the benchmark check passes on them as long as AWS defaults hold |
| 5.2 | No security group ingress to admin ports (22, 3389) from 0.0.0.0/0 | Met | No rule in the repo opens 22 or 3389 to the internet. The only world-open ingress is 80 and 443 on the ingress load balancer security group (`network/ingress.tf`). Access is SSM Session Manager over private endpoints (`network/endpoints.tf`), no bastion, no public SSH |
| 5.3 | No security group ingress to admin ports from ::/0 | Met | Same as 5.2, no IPv6 rule exists |
| 5.4 | Default security group restricts all traffic | Met | `aws_default_security_group.hub`, `aws_default_security_group.prod` and the standby network module's default group, all with no rules. Default groups in accounts with no VPC defined here are not covered |
| 5.5 | Peering routing tables least access | N/A (demo) | No VPC peering exists. Connectivity is through Transit Gateway, with inspection routing (`routing.tf`) forcing egress and return traffic through the firewall |
| 5.6 | EC2 uses IMDSv2 only | Met | SCP `require-imdsv2` (Sandbox, Workloads), declarative policy `instance_metadata_defaults`, and `http_tokens = "required"` on the compute launch template, node group, Image Builder and compute defaults. Instances in OUs without the SCP rely on the launch templates alone |
| Beyond CIS | Internet-facing edge inspected | Met | The only public listener is the ingress load balancer (`ingress.tf`), behind a WAF web ACL with the IP reputation list, a per-IP rate limit and the Common and known-bad-input rule groups. Every request and its verdict is logged to `aws-waf-logs-*` in log-archive (`terraform/waf-logs.tf`). Firewall Manager is administered from the security account with its org-wide WAF policy written and off (`fms.tf`) |

## Summary of gaps

Not met, in the order they are most worth closing, are the CloudTrail to CloudWatch
Logs integration (3.4) with the metric filters it unlocks (4.1 to 4.15), S3 data
events on the trail (3.10, 3.11), the `terraform-user` key (1.12, 1.14), the
security contact (1.2) and a support role (1.17). Partial controls are root MFA and
key removal are manual (1.4 to 1.6), the Config recorders are scoped down for
cost (3.5), the admin persona is unbounded by design (1.16), and Access Analyzer
has one known miss (1.20). The first two groups are cost or operator decisions
and none of them is hidden by a suppressed finding.

## Data tier and workload (Phase 5/6)

| Control | Implemented by |
|---|---|
| RDS encryption at rest with CMK | `aws_db_instance.prod` (`storage_encrypted`, `kms_key_id`) |
| RDS not publicly accessible | `aws_db_instance.prod` (`publicly_accessible = false`), private subnets, no IGW/NAT |
| RDS credential not in code | `manage_master_user_password` (RDS-managed secret in Secrets Manager) |
| Database reachable only from the app tier | `aws_security_group.db` ingress from the app SG only, plus the data NACL |
| Immutable backups | `aws_backup_vault_lock_configuration.prod` (WORM); cross-region copy is opt-in after region approval |
| EKS secrets encrypted in etcd | `aws_eks_cluster.prod` `encryption_config` with a CMK |
| EKS private control plane | `aws_eks_cluster.prod` (`endpoint_public_access = false`) |
| Pod-scoped IAM, no static keys | IRSA via `aws_iam_openid_connect_provider.eks` (`irsa.tf`) |
| EKS control-plane audit logging | `aws_eks_cluster.prod` `enabled_cluster_log_types` |
| Image scanning | ECR scan-on-push + Inspector enhanced scanning (`ecr.tf`) |
| Only private registry pulls | No internet path + hub firewall allowlist; pull-through cache mirrors into ECR |
| Hardened standalone image | Image Builder: Amazon STIG + shared `cis_baseline` role, tested after reboot (`imagebuilder.tf`) |
| IMDSv2 only | SCP `require-imdsv2`, declarative policy `instance_metadata_defaults` (owns the account default), node launch template and instances at hop limit 1 |
| EBS encrypted by default | SCP `require-encrypted-ebs`, Workloads declarative policy, default CMK (`compute-defaults.tf`) |
| Only approved images | Declarative policy `allowed_images_settings` (Amazon AL2023 + prod golden AMIs; Workloads adds the EKS-optimized AL2023 node images) |
| OS patching | SSM patch baseline, patch group and scan/install associations (`ssm-patching.tf`) |

## Preventive controls beyond CIS scoring

The SCPs enforce several controls preventively that CIS only checks detectively:
region lockdown (`region-lockdown`), deny leaving the org (`deny-leave-org`),
deny disabling the detective services or tampering with any trail
(`deny-disable-detective`), deny public S3 (`deny-public-s3`), and require S3
encryption (`require-s3-encryption`). Accounts in the Suspended OU are frozen
by `deny-all`. A preventive deny is stronger than a
detective finding, so where both are possible this zone denies.

## Where each SCP is attached, and why

| SCP | Attached at | Why there |
|---|---|---|
| `deny-root-user`, `deny-leave-org` | Root | Applies to every member account without exception |
| `deny-disable-detective` (Config, GuardDuty, Security Hub, Access Analyzer, CloudTrail tampering) | Root | The detective services and the org trail are org-wide, so the guard is too. The CloudTrail and Config statements exempt only `OrganizationAccountAccessRole`, the operator break-glass role, so a member-owned trail (the secrets scanner's `secops-trail`) or a stale lab recorder can still be torn down. GuardDuty, Security Hub and Access Analyzer have no exemption. CI roles and Identity Center personas are not exempt |
| `deny-public-s3` | Root | A public bucket leaks the same data from dev or sandbox as from prod. The account-level public access block statement exempts the break-glass role so the block can be set once per account |
| `region-lockdown` | Security, Infrastructure, Sandbox, Workloads, Deployments | Every OU with member accounts. Security was missing it until 2026-11-20; all of its services run in us-east-1 (checked across all 17 regions) |
| `require-s3-encryption` | Infrastructure, Workloads | The OUs that hold the platform's data. Not yet on Security or Sandbox: S3 has encrypted every new object by default since 2023, so the SCP's job is forcing an explicit KMS header, and widening it means first checking every writer in those accounts sends one (the backup-verify heartbeat needed exactly that fix). Open item |
| `require-imdsv2`, `require-encrypted-ebs` | Sandbox, Workloads | The OUs that run EC2 |
| `deny-all` | Suspended | Account lifecycle. Moving an account here freezes every principal in it before closure; CloseAccount runs from the management account, which no SCP binds |

The root is at the AWS limit of 5 SCPs per target (`FullAWSAccess` plus four),
which is why the CloudTrail guard is a statement inside `deny-disable-detective`
instead of a policy of its own. The management account is never bound by an SCP,
so the org trail it owns is protected by being in that account, and its changes
go through the gated governance pipeline.
