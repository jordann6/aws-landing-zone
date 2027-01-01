# ADR-0024: Service quota alarms on the security-findings topic

- **Status:** proposed (S1b)
- **Date:** 2026-12-15

## Context

A quota hit shows up as a failed launch or a failed apply, usually at the worst time.
The organization already runs close to one limit (SCPs per organization, see the
ORG-4 gate), and the lab and demos burst vCPU, so quota headroom needs a heads-up
before the limit, not after.

CloudWatch can alarm on quotas only where AWS publishes a usage metric. The AWS/Usage
namespace covers a small set of services, and the `SERVICE_QUOTA()` metric math
function reads the matching quota so one alarm can compare usage to the limit.

## Decision

- **Alarm on what AWS/Usage publishes.** `observability/quota-alarms.tf` alarms on
  running On-Demand Standard EC2 vCPUs in the prod account, as
  `100 * usage / SERVICE_QUOTA(usage)`.
- **80 percent threshold.** Quota raises can take hours to days, and a demo can add
  tens of vCPUs in minutes. At 80 percent there is still room to request an increase
  or stop a lab before launches fail, and it stays quiet at normal usage. It is one
  variable, `quota_alarm_threshold_percent`, so it can move per need.
- **Existing topic.** Alarms notify the `security-findings` topic, whose email
  subscription is confirmed, so no new subscription step is needed. The topic policy
  and key policy gain a CloudWatch statement scoped to the prod account and to alarm
  names that start with `quota-`.
- **ALARM only.** No OK notification, this is a heads-up and not an incident.

## Quotas that are not alarmable this way

AWS does not publish usage metrics for these, so they get a scheduled check instead,
not built in this change.

- **VPCs per region, Elastic IPs, NAT gateways per AZ.** Count with EC2 describe calls
  and compare to the Service Quotas value.
- **IAM roles per account.** `iam:GetAccountSummary` returns `Roles` and `RolesQuota`.
- **SCPs per organization.** Count policies of type SERVICE_CONTROL_POLICY in the
  management account and compare to the limit, the same count the ORG-4 gate uses.

The idea is one scheduled Lambda per account, run daily by EventBridge Scheduler, that
publishes each ratio as a custom metric. The same percent alarm then applies, with
the same threshold and topic. Trusted Advisor service limit checks would cover much
of this but need a Business support plan.

## Consequences

- Only EC2 vCPU is covered live. Other AWS/Usage quotas can be added as one more
  entry in `local.quota_alarms` once the metric dimensions are confirmed in the account.
- Alarms sit in the prod account only. Add another source account by adding a provider
  alias and the account to the topic policy condition.
- The alarm reports missing data as not breaching, so a quiet account never alarms.
