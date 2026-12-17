# S2 case study, organization security services

This is the record of how the landing zone's detection and prevention services
were turned on for every account, tested by attacking the sandbox account, and
what the tests found. The decisions are in [ADR-0010](adr/0010-guardrail-hardening.md),
[ADR-0011](adr/0011-forensics-account.md), [ADR-0012](adr/0012-securityhub-central-configuration.md)
and [ADR-0013](adr/0013-org-s3-block-public-access.md). The attacks live in the
companion repository [cloud-security-lab](https://github.com/jordann6/cloud-security-lab),
in its LZ mode.

![S2 security services](s2-security.png)

Figure 1. Every service is delegated to the security account and enrolls members
automatically. The solid arrows from GuardDuty and Security Hub to the
`security-findings` topic are the alerting path, and the forensics runbook is a
one-way subscriber to it. Only the Inspector path into Security Hub was measured
end to end, so GuardDuty, Macie and Access Analyzer are drawn without an
unmeasured edge. Source is [s2-security.py](s2-security.py).

## The problem

By the end of S1 the organization had GuardDuty, Config and an organization
trail, but three things were unproven. Nobody had checked that the services
actually covered every account, only that their delegation resources existed.
Nothing proved that a real attack would be seen, how fast, and by which service.
And detection says nothing about prevention, so a public bucket could be reported
after the fact while still being public.

S2 closes those gaps in order. Enroll every account, attack the sandbox account
the way an intruder would, read the detections from the security account, and
fix whatever the numbers show as missing.

## What was built

| Service | What it does here | Where |
|---|---|---|
| GuardDuty | Delegated to security, `ALL` auto-enable, plus the S3 data events, EKS audit logs, EBS malware protection, RDS login events and Lambda network logs plans. Runtime monitoring is left to the EKS and EC2 layers that need an agent | [terraform/detective.tf](../terraform/detective.tf) |
| Security Hub | CENTRAL configuration, one `lz-baseline` policy on the organization root with CIS 3.0, CIS 1.4.0 and FSBP, finding aggregation on | [terraform/detective.tf](../terraform/detective.tf), [ADR-0012](adr/0012-securityhub-central-configuration.md) |
| Inspector | Delegated to security with auto-enable for EC2, ECR and Lambda standard scanning, Lambda code scanning off | [terraform/detective.tf](../terraform/detective.tf) |
| Macie | Delegated to security with auto-enable | [terraform/detective.tf](../terraform/detective.tf) |
| Detective | Delegated to security with a behavior graph and auto-enable | [terraform/detective.tf](../terraform/detective.tf) |
| Access Analyzer | One organization analyzer, `lz-org-external-access`, in security | [terraform/detective.tf](../terraform/detective.tf) |
| Prevention | The `deny-disable-detective` SCP also denies disabling Macie, Detective and Inspector and removing their delegated admins, in the same policy so it costs no sixth root SCP slot | [accounts/policies/deny-disable-detective.json](../accounts/policies/deny-disable-detective.json), [ADR-0010](adr/0010-guardrail-hardening.md) |
| S3 Block Public Access | An organization S3 policy, `block-public-access-all`, at the root turns on all four settings in every account | [accounts/s3-block-public-access.tf](../accounts/s3-block-public-access.tf), [ADR-0013](adr/0013-org-s3-block-public-access.md) |
| Alerting | GuardDuty and Security Hub findings at high and critical severity go to the `security-findings` SNS topic, which has the forensics starter and an email subscription. The email address comes from the `alert_email` variable, so it is never in the repository | [observability/security-findings.tf](../observability/security-findings.tf) |

The GuardDuty plans, Macie, Detective and Inspector each have a variable switch,
because they bill by volume and the organization budget was already tight.

## Key decisions

**Central configuration for Security Hub, not auto-enable.** S1 set
`auto_enable = true`, which only enrolls accounts created after it is switched on.
The member list held two accounts, so eight of the ten existing accounts,
sandbox included, were never enrolled, and the standards scored the security
account and almost nothing else. CENTRAL with one policy on the root fixes
current and future accounts together. The cost is that a policy error now reaches
every account at once, so the first apply was watched. The rejected option was
enrolling the missing accounts one by one, which would have fixed today and
broken on the next account vended.

**Delegate everything to the security account.** Day-to-day security work stays
out of the management account that can change the organization. The cost is
bootstrap work, since each delegation needs its own permissions and trusted
access before the service accepts the administrator.

**Block public buckets, do not only report them.** Access Analyzer and Macie
detect exposure after it exists. The lab showed nothing prevented it, so ADR-0013
adds the account-level setting through one organization S3 policy and keeps the
`deny-public-s3` SCP as a second layer that stops anyone relaxing it. The rejected
option was a new SCP, because the root already holds the five SCPs AWS allows and
an SCP cannot create a setting, only forbid changing one.

**Measure detections by polling the security account.** The lab records the
seconds from the attack to each detection, read from the delegated admin, so the
numbers include the delay a responder would see. A missing detection is recorded
as `none`, not left out.

**Wire the lab into the shared gate with narrow exceptions.** The lab ships a
decoy IAM key and one deliberately open security group. platform-guardrails
NET-5 and NET-1 skip those two resources only when they are tagged `lz-lab = "true"`,
with unit tests for the untagged, false-tag and no-tag cases. Every other key or
open group still fails the gate. The alternative was disabling the rules for the
lab repo, which would have left the lab unchecked entirely.

## What the attacks found

All scenarios run in the sandbox account only, with fabricated data, and every
resource is tagged `lz-lab=true`. A cleanup script fails the run if anything with
that tag is still live.

| Scenario | Detector | Time to detection |
|---|---|---|
| 01 Leaked instance credentials | GuardDuty | 1,319 s |
| 05 Unencrypted EBS volume | Service control policy | 6 s, denied at the API |
| 06 Crypto mining DNS lookup | GuardDuty | 247 s |
| 07 Open SSH security group | Config, then Security Hub | 138 s, then 172 s |
| 08 Public bucket and cross-account role | Access Analyzer | none |
| 09 Macie with fake PII | Macie | 296 s for the finding, 703 s for the job |
| 10 Old image in ECR | Inspector, then Security Hub | 186 s, then 217 s, 20 findings |

Scenario 10 pushed an Amazon Linux 2 image from January 2021 in 56 seconds.

## What broke along the way

Real defects and gaps only, each sourced from a pull request or the lab record.

1. **The first S1 apply created 13 of 17 resources and failed on four.** Access
   Analyzer needed its service-linked role in the management account. GuardDuty EBS
   malware protection needed its own trusted access principal. Designating Macie's
   delegated admin already enables Macie, so the explicit account resource
   returned a conflict. Inspector had to be enabled in the security account before
   its organization configuration could be set ([#73](https://github.com/jordann6/aws-landing-zone/pull/73)).
2. **AWS edited a GuardDuty feature behind Terraform's back.** It added
   `RDS_DATA_RISK` under the RDS login events plan, and the next plan tried to strip
   it, forcing a destroy and recreate that blocked an unrelated governance apply.
   The feature resources now ignore changes to the sub-settings ([#75](https://github.com/jordann6/aws-landing-zone/pull/75)).
3. **Security Hub covered two accounts, not ten.** Found by listing members before
   S2. Central configuration fixed it ([#78](https://github.com/jordann6/aws-landing-zone/pull/78)),
   and the first apply failed halfway because the policy needs an explicit
   `security_controls_configuration` block when the service is enabled
   ([#79](https://github.com/jordann6/aws-landing-zone/pull/79)).
4. **An Access Analyzer guard existed with no analyzer behind it.** The SCP already
   denied disabling an analyzer that had never been created. S1 added the
   organization analyzer.
5. **The Inspector scenario hung for five minutes.** Sandbox was not an Inspector
   member, the enable call was denied, and the script kept waiting. Sandbox was
   associated from the security account with ECR scanning on, and that is kept on
   deliberately.
6. **No account had S3 Block Public Access.** A public bucket policy and turning off
   the bucket-level block both succeeded in sandbox, and the root SCP only denied
   changing an account setting that was never created. Fixed by ADR-0013, which
   needed AWS provider 6.x because the `S3_POLICY` type is rejected by 5.100.
   Terraform plans across the major bump showed no other change.
7. **A Security Hub filter returned nothing.** `ResourceId` accepts `EQUALS` or
   `PREFIX` only, so a `CONTAINS` match never matched. The lab now uses the exact ARN.

## Still open

- **Macie findings never reached Security Hub** in 30 minutes, in either account,
  though publishing of classification findings is on. Not explained.
- **Access Analyzer did not flag a role trusting an AWS-owned account** in 35
  minutes. That account may be treated as trusted by design, so the test needs
  repeating with a non-AWS external account.
- **Scenario 08 has not been rerun since Block Public Access went on.** The
  recorded evidence still says the bucket half was not blocked. The expectation
  is that the API now refuses the public policy, and the evidence has to be
  replaced to show it.
- **Security Hub's member list omits sandbox** though its Config rules exist. This
  looks harmless and is unexplained.
- **Only GuardDuty and Inspector** were observed reaching Security Hub end to end
  in the lab.

## What changes at production scale

- Run the scenarios on a schedule and alert when any time-to-detection regresses
  past a budget, instead of one run by hand.
- Send a missing detection to the owning team as a ticket.
- Ship GuardDuty runtime monitoring and Inspector Lambda code scanning, which are
  off here because they need agents or bill by volume.
- Route findings into a case system or SIEM, not one email address and a Lambda.
- Replace the single maintainer with separate reviewers on the `org-apply` gate.
- Add an organization resource control policy for the data perimeter, which is
  planned work and not built.
