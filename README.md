# AWS Landing Zone

A Terraform AWS landing zone: an eleven-account organization with guardrails
attached at the root, centralized audit and detection (GuardDuty, Security Hub, Inspector,
Macie, Access Analyzer) with AWS Config recording in every account, a shared Transit Gateway that sends all workload egress
through Network Firewall, an internet-facing edge behind AWS WAF, and a private
EKS and Multi-AZ PostgreSQL reference workload. Every root that changes the
organization or the hourly stack applies through a reviewer-gated CI pipeline. It is one of three isolated landing zones (AWS,
Azure, GCP) built to the same design.

![AWS landing zone overview](docs/overview.png)

The retained foundation (blue) stays up between sessions and costs a few dollars
a month. Every member account inherits its SCPs. The network and prod layers
(orange) bill by the hour, so the pipeline builds them for a proof and destroys
them afterwards. The prod VPC has no NAT gateway or internet gateway of its own:
its only way out is the Transit Gateway, the firewall's domain allowlist and the
hub NAT. Inbound traffic takes a separate path, through a WAF web ACL to a load
balancer in two DMZ subnets of the hub. The [full diagram](#full-diagram) shows
every control and account.

## The problem

AWS estates that grow without a landing zone end up in the same place.
Workloads share accounts, so a mistake in dev can reach prod data. Root
credentials get used. Each account keeps its own CloudTrail, or none, so "who
did that" has no single answer. VPCs reach the internet through their own NAT
gateways with nothing inspecting what leaves. Demo infrastructure that bills by
the hour gets forgotten.

This repo makes those decisions once, at the organization: an account per tier,
SCPs that member accounts cannot opt out of, one organization trail into a
locked bucket, one inspected egress path, and a pipeline where nothing billable
comes up without a reviewer approving it.

## Key decisions

**Bespoke Terraform instead of Control Tower and the Landing Zone Accelerator.**
The accelerator would stand up most of the governance from a config file, and in
a real organization it is usually the right base. Here every SCP, key policy and
route is hand-written so each control is visible in code review, the hourly
layers can be destroyed on their own, and the same design can be built on Azure
and GCP side by side. Full reasoning:
[accelerator-vs-bespoke](docs/accelerator-vs-bespoke.md).

**Centralized egress inspection on a shared Transit Gateway.** Prod has no NAT
or IGW. Egress goes through the TGW to an inspection VPC in the network account,
through Network Firewall's domain allowlist, then the hub NAT. That gives one
chokepoint to log and police, at the price of a hub every spoke depends on.

**Organization-wide controls at the root, inside AWS's five-SCP limit.** The
CloudTrail tampering deny was attached to Prod alone while the code comment
called it organization-wide, and the public S3 deny sat on Prod too. A root
holds at most five SCPs and already held four, so the tampering statements
went into the existing detective-services policy instead of a sixth. Each
member deny exempts only `OrganizationAccountAccessRole`, the break-glass path.
Attaching per OU was the rejected option, because an OU added later would
start without the control. Placement and reasoning for every SCP are in
[cis-mapping](docs/cis-mapping.md#where-each-scp-is-attached-and-why).

**SCPs checked at pull-request time as well as at the API.** An SCP enforces
only after its change has merged and applied, and Terraform plans most of the
ways to break one. A sixth SCP on the root plans cleanly and fails at apply, and
an attachment moved from the root to an OU reads as "attached" in review. OPA
reads the organization on every pull request. The generic rules (at most five
SCPs per target, no unattached SCP, Deny-only statements, no unconditional deny
outside the Suspended OU) live in platform-guardrails v1.12.0 for any org repo,
and this org's rules (the account map, the four root SCPs, the region
exemptions, the CloudTrail tamper statement) live in `policy/`. Relying on
review was the rejected option, because review is what missed finding 7.
[ADR-0008](docs/adr/0008-org-policy-gate.md).

**Central configuration for Security Hub, and prevention beside detection.**
Security Hub's auto-enable only reaches accounts created after it is switched on,
so eight of ten existing accounts were never enrolled and the standards scored
almost nothing. One CENTRAL policy on the root now owns CIS 3.0, CIS 1.4.0 and
FSBP in every current and future account, at the price of a policy error
reaching every account at once. Enrolling accounts one by one was the rejected
option. Attacking the sandbox account then showed a public bucket was detected
but not prevented, so an organization S3 policy turns on account-level Block
Public Access everywhere and the SCP stays as a second layer.
[ADR-0012](docs/adr/0012-securityhub-central-configuration.md),
[ADR-0013](docs/adr/0013-org-s3-block-public-access.md),
[S2 case study](docs/s2-security-services.md).

**WAF at the edge, Network Firewall for egress.** Ingress is HTTP, so it is
inspected at layer 7 by a WAF web ACL on the load balancer, with AWS's IP
reputation list first, a per-IP rate limit, then the Common and known-bad-input
rule groups. Egress stays on the firewall's domain allowlist. Firewall Manager
would push the same web ACL to every load balancer in the Workloads and
Infrastructure OUs, and its policy is written in `terraform/fms.tf`, but it
bills about $100 per policy per region per month, so the flag stays off and the
one web ACL is managed directly.

**Split plan and apply identities in CI.** A pull request can only reach a
read-only plan role. The write role exists only inside a reviewer-gated
environment, and IAM trust (not the workflow file) enforces that pairing. The
apply replays the exact plan the reviewer approved, then replans every root and
fails if the second plan is not empty. The rejected shortcut was letting the
plan role assume `OrganizationAccountAccessRole`, which would have made
"read-only" admin from any PR. The organization (`accounts/`) and governance
(`terraform/`) roots moved behind the same gate, on their own `org-apply`
environment, so an SCP change gets a CI plan on the pull request and a reviewer
before it applies. [ADR-0004](docs/adr/0004-gated-infra-pipeline.md).

**Reboot is the only automated remediation.** The standing remediation Lambda
reboots only instances tagged `Monitored=true`, and the IAM permission carries
the same tag condition, so a bug in one layer cannot widen the other. A 15
minute cooldown and a circuit breaker after 3 attempts in an hour stop a
flapping alarm from becoming a reboot loop. It runs in dry run by default.
[ADR-0005](docs/adr/0005-remediation-safety-model.md).

**Retained versus temporary layers.** The organization, governance and
observability stay up. Network, workload and delivery cost about $1.16 an hour,
so they live in their own roots and are destroyed after each proof. Terraform
state sits in a dedicated, KMS-encrypted backend that no plan can delete
([ADR-0003](docs/adr/0003-dedicated-state-backend.md)).

## What the live runs found

Plans, unit tests and the static gates passed on all of these. The first was
caught while designing the pipeline and the seventh in a review of the SCPs
against their documentation. The rest surfaced only against the real
organization.

1. **The CI roles could never have been assumed.** This repository's OIDC
   tokens carry immutable subjects (`repo:owner@id/repo@id:...`), and the trust
   policies matched the plain `repo:owner/repo:...` form. Nothing had noticed because nothing credentialed had ever
   run. Found while designing the pipeline, fixed in `bootstrap/` before the
   first run.
2. **Every gated apply was silently skipped.** The `setup-terraform` wrapper
   reports exit code 2 from `plan -detailed-exitcode` as 0, so "has changes" was
   always false. Network planned 50 resources and applied none. Fixed in
   platform-guardrails v1.7.1 by turning the wrapper off in plan steps, with a
   self-test that asserts codes 2 and 0 come through.
3. **A role re-created its own log group after teardown.** The hub flow-log role
   held `logs:CreateLogGroup`, so log delivery recreated `/vpc/hub-flow` outside
   Terraform after a destroy. The next apply stopped at 47 of 50 resources with
   `ResourceAlreadyExistsException`. The permission was removed.
4. **Forensics captured evidence before the snapshot existed.** The runbook
   copied the snapshot while it was still `pending`. Containment had already
   worked, so the drill failed only at evidence. Fixed with a `SnapshotNotReady`
   retry.
5. **An SCP made a resource impossible to destroy.** The Workloads OU denies
   `ec2:DisableEbsEncryptionByDefault`, so destroying the EBS encryption default
   failed. The declarative policy already owns that setting, so the workload root
   now drops it with a `removed` block instead of a manual `terraform state rm`.
6. **The hourly cost alarm never fired.** The TTL guard runs on GitHub's cron,
   which delays or drops scheduled runs. The gated destroy and its post-destroy
   check are the real control; the TTL guard is a backstop.
7. **Two SCPs were scoped narrower than the docs said, and one blocked its own
   fix.** The CloudTrail tampering deny and the public S3 deny were attached to
   Prod only. The S3 policy also denied every `s3:PutAccountPublicAccessBlock`,
   so widening it unchanged would have stopped any account from turning the
   account-level block on. The statement now denies that call to everyone but
   the break-glass role, and both policies sit at the root.
8. **Our own SCP protected the recorders it was meant to replace.** AWS Config
   allows one recorder per account per region, and old lab recorders in prod and
   sandbox blocked the org-wide StackSet. The root SCP denies deleting Config, so
   Terraform could not clear them either. The Config statement gained the same
   break-glass exemption, the old recorders were removed under that role, and
   the StackSet then deployed to all seven target accounts.
9. **The Firewall Manager admin association failed on first apply.** Seconds
   after trusted access was enabled, `AssociateAdminAccount` returned
   `InvalidOperationException`. A retry succeeded, and an `import` block brought
   the association back under Terraform, so the next gated plan was empty.
10. **A read-only plan could not see Lambda environment variables.** The first
    gated bring-up with the secret-rotation functions applied all three roots,
    then failed the empty second plan. The member `gha-plan` denied
    `kms:Decrypt` everywhere, and Lambda decrypts a function's environment with
    the caller's permissions, so every plan saw the variables as missing and
    added them again. Decrypt is now allowed only through Lambda
    (`kms:ViaService`), and `GetSecretValue` and the other data reads stay
    denied.
11. **The destroy workflow skipped the network.** With the workload on its host
    profile the delivery job is skipped, and the network job, which had no `if`
    of its own, inherited that skip through `needs`. The workload went down and
    the hub firewall stayed up. The network job now carries the same
    `!cancelled()` guard as the workload job (#60), and the next run removed it.
12. **Pod Identity sits outside the egress allowlist.** The firewall allows
    `.amazonaws.com`, but EKS Pod Identity calls `eks-auth.<region>.api.aws`,
    and the prod VPC had no endpoint for it. A lab cluster in prod started
    Karpenter with no credentials until it added its own `eks-auth` endpoint.
    That endpoint belongs in the workload root's list.

13. **Security Hub covered two accounts, not ten.** The S1 setting enrolled only
    accounts created after it was switched on. Central configuration fixed it, and
    its first apply failed halfway on a missing `security_controls_configuration`
    block (#78, #79).
14. **No account had S3 Block Public Access.** The lab created a public bucket
    policy in sandbox, and the root SCP only denied changing a setting nobody had
    created. An organization S3 policy fixed it, which needed AWS provider 6.x
    (ADR-0013). The lab also left two detection gaps open, a Macie finding that
    never reached Security Hub and an Access Analyzer miss, both listed in the
    [S2 case study](docs/s2-security-services.md#still-open).

## Status

| Layer | State | Last run |
|---|---|---|
| Organization, governance, observability | Retained | Continuous |
| Governance pipeline (`accounts/`, `terraform/`) | Gated through `apply-governance.yml` | 2026-11-20 |
| Infra pipeline (network, workload, delivery, ingress) | Proven through CI, destroyed | 2026-11-20 |
| Root SCPs, Suspended and Deployments OUs, account map | Retained; denials proven | 2026-11-20 |
| Org-wide AWS Config (StackSet recorders, aggregator) | Retained | 2026-11-20 |
| Drift detection (`accounts/`) | Live, daily; proven by a hand-edited tag | 2026-10-26 |
| Org policy gate (OPA over `accounts/` and its SCP JSON) | Live on every pull request; seven mutation proofs pass in CI | 2026-12-08 |
| Compute baseline | Proven, destroyed; guardrails stay live on the Sandbox and Workloads OUs | 2026-10-06 |
| Incident tooling | Proven, responder destroyed; forensics runbook and finding routing retained | 2026-10-17 |
| Standing controls (`uptime/`, `backup-verify/`, `remediation/`) | Retained; failure proofs passed, including the stale-backup alarm | 2026-10-17 |
| Warm standby (us-west-2) | Proven, destroyed; a second hub was designed, not built | 2026-10-07 |
| Workloads on the prod VPC (two EKS labs) | Proven, destroyed | 2026-12-06 |
| Security services (GuardDuty, Security Hub central configuration, Inspector, Macie, Detective, Access Analyzer) | Retained; delegated to security with auto-enroll | 2026-12-13 |
| Organization S3 Block Public Access | Retained; applied from `accounts/` | 2026-12-15 |

Closeout records for each teardown are in [docs/completion.md](docs/completion.md).

## Proven in live runs

Every layer below was deployed, proven against the real organization, and torn down.
Results are from applied saved plans, not from plans alone: by the operator for
the earlier layers, and by CI behind reviewer gates for the infra pipeline.

| Layer | What was proven | Where |
|---|---|---|
| Infra pipeline | 223 resources applied through CI on 2026-11-20 (network 65 including the ingress edge, workload 128, delivery 30), the second plan empty after one fix, then gated destroy with the hourly check passing on each root and every member account swept to zero billable resources. The first proof, 196 resources on 2026-10-15, stopped safely at 47 of 50 network resources on a defect | [ADR-0004](docs/adr/0004-gated-infra-pipeline.md) |
| Ingress WAF | Clean request 200; path traversal, a Log4Shell header and an empty User-Agent 403; a burst blocked by the rate rule after about 180 requests. 237 log records reached the log-archive bucket from the network account, including real internet scanners blocked on `/.env` and by the IP reputation list within minutes of going live | [network/ingress.tf](network/ingress.tf) |
| Root SCPs | IAM policy simulator against a dev Identity Center role, before and after. CloudTrail stop, delete, update and event-selector changes and the account public access block went from allowed to explicitly denied by the organization; the break-glass role stays allowed | [cis-mapping](docs/cis-mapping.md) |
| Suspended OU | Sandbox moved into Suspended, an S3 list was denied by the deny-all SCP, moved back 16 seconds later with an empty accounts plan | [accounts/ous.tf](accounts/ous.tf) |
| Account vending | Eight accounts moved from per-account resources to one map with `moved` blocks; the gated apply was 0 added, 0 changed, 0 destroyed | [accelerator-vs-bespoke](docs/accelerator-vs-bespoke.md) |
| Org-wide Config | StackSet recorders in all seven target accounts, a management recorder, and the security account's organization aggregator reporting all nine accounts as succeeded | [terraform/config-org.tf](terraform/config-org.tf) |
| Drift detection | A hand-edited Sandbox OU tag failed the daily run and opened issue [#40](https://github.com/jordann6/aws-landing-zone/issues/40) naming the OU and its changed attributes; reverting the tag closed it on the next run, about 3 minutes end to end | [Drift detection](#drift-detection) |
| Guardrails and compute | 20/20 guardrail denials, hardened golden AMI after reboot, private management instance 17/17 | [compute-baseline](docs/compute-baseline.md) |
| Secrets scanner | Cross-account scan of all members, positive control flagged, value reads explicitly denied | [secrets-lifecycle](docs/secrets-lifecycle.md) |
| Incident tooling | Finding to forensics runbook, isolation drill with encrypted evidence, forced alarm to RDS failover in about 35 seconds; standing uptime alarm handled notify-only with an Amazon Nova Lite summary | [incident-response](docs/incident-response.md) |
| Standing controls | Failing uptime check alarms; empty backup bucket alarms; heartbeat producer writes to the bucket; remediation dry run, reboot, cooldown, unmonitored skip and circuit breaker, plus real CPU load raising the alarm in dry run | [standing-controls](docs/standing-controls.md) |
| Org backup | Organization backup policy on the Prod OU ran on its own two nights running into a Vault Lock vault; the newest recovery point restored to a new table and all 25 items matched. A manual StartBackupJob was denied for every caller and the cause was not found | [backup](backup/) |
| Warm standby | us-west-2 replica on a multi-region key, DNS failover, automated promotion, 8/8 checks | [warm-standby-design](docs/warm-standby-design.md) |
| Security services | Seven lab scenarios run against the sandbox account and read from the security account. Leaked credentials reached GuardDuty in 1,319 s and a crypto DNS lookup in 247 s, an open SSH group reached Config in 138 s and Security Hub in 172 s, and an old ECR image reached Inspector in 186 s and Security Hub in 217 s with 20 findings. An unencrypted EBS volume was denied by SCP in 6 s. Macie found fake PII in 296 s but the finding never reached Security Hub, and Access Analyzer did not flag a role trusting an AWS-owned account | [S2 case study](docs/s2-security-services.md), [cloud-security-lab](https://github.com/jordann6/cloud-security-lab) |
| Organization S3 Block Public Access | Applied through the gated `accounts/` root, and a public bucket policy in sandbox is now denied by BlockPublicPolicy. The lab's public bucket scenario has not been rerun yet | [ADR-0013](docs/adr/0013-org-s3-block-public-access.md) |
| Workloads on the prod VPC | Two EKS labs ran as private clusters in the prod VPC with every image from an ECR mirror and egress only through the hub firewall. The segmentation lab saw a non-allowlisted host dropped at the firewall. A real GuardDuty runtime finding from the self-healing lab reached the forensics runbook, which quarantined both affected nodes and copied encrypted snapshots | [k8s-self-healing-platform](https://github.com/jordann6/k8s-self-healing-platform), [eks-network-segmentation](https://github.com/jordann6/eks-network-segmentation) |

Not proven, stated plainly: a real
reboot following real CPU load (only dry run so far),
and a live listing of us-west-2 after the standby was
destroyed (Terraform's destroy and empty state are the evidence). Designed and
not built: hybrid connectivity ([ADR-0006](docs/adr/0006-hybrid-connectivity.md)),
external IdP federation ([access model](docs/access-model.md#external-identity-provider-production-design)),
and the Firewall Manager policy.

## Companion repositories

The incident tooling runs here as a landing-zone control. The projects are separate
repositories with their own history and a landing-zone mode:

| Repository | Role in this landing zone |
|---|---|
| [aws-incident-forensics](https://github.com/jordann6/aws-incident-forensics) | Containment and evidence runbook, a standing control in the security account |
| [aws-incident-responder](https://github.com/jordann6/aws-incident-responder) | Private n8n remediation workflow in the prod account, hourly; notify-only for the standing alarms |
| [aws-secrets-lifecycle](https://github.com/jordann6/aws-secrets-lifecycle) | The scanner deployed into the security account |
| [k8s-self-healing-platform](https://github.com/jordann6/k8s-self-healing-platform) | EKS lab that runs in the prod VPC in its landing zone mode (`EKS_NETWORK=lz`) |
| [eks-network-segmentation](https://github.com/jordann6/eks-network-segmentation) | EKS segmentation lab, same landing zone mode, with a row that proves the firewall |

The portfolio write-up is the AWS Landing Zone case study at
[jordandesigns.io](https://jordandesigns.io).

## Full diagram

![AWS landing-zone architecture and resource lifecycle](docs/architecture.png)

The diagram shows the infrastructure design and configured relationships, not a
running application or proof of traffic. Blue clusters are retained: the organization,
governance, observability and the standing controls. Orange clusters are temporary: the
network, workload, compute and delivery layers, the incident responder and the us-west-2
standby, all destroyed after their proofs. The grey cluster is the GitHub pipeline. The
responder's ops-alarms node is the shared-services topic, drawn again inside the
responder. Dev, test and sandbox accounts exist without deployed spoke VPCs. Cross-region
backup is disabled; the standby uses a cross-region RDS replica.

## Account and policy boundaries

Six OUs sit under the root. Security, Infrastructure, Workloads and Sandbox hold
eight member accounts at first, security, network, shared-services, log-archive,
dev, test, prod and sandbox. The finops and forensics accounts were vended later,
which makes eleven accounts with the management account. Suspended carries a deny-all SCP and is where an account
goes before it is closed. Deployments is for a CI/CD account, defined in the
account map and off by default because the organization is one account short of
its quota.

The root holds five SCPs, the most AWS allows: FullAWSAccess, deny root use,
deny leaving the organization, deny public S3, and deny disabling detective
services, which also covers CloudTrail tampering and AWS Config. Every OU except
Suspended adds the region lockdown, and Infrastructure and Workloads add S3
encryption. The organization also supplies a tag policy. The management account
is exempt from SCPs and needs its own hardening.

Accounts are one `for_each` map in `accounts/accounts.tf`, so a new account is a
new entry. [accelerator-vs-bespoke](docs/accelerator-vs-bespoke.md) maps that
pattern to Account Factory for Terraform.

Accounts carry `close_on_deletion = false` and `prevent_destroy`. Never close or
suspend them as part of a demo teardown. Organizations, OUs, SCPs and idle accounts
have no direct service fee; resources retained in those accounts can still bill.
Permanent RAM organization onboarding lives in the accounts root, so destroying
the network does not disable sharing for future demos.

## Terraform layers

| Root | Purpose | Lifecycle |
|---|---|---|
| `accounts/` | Organization, OUs, the account map, SCPs, tag policy, delegated administrators and RAM organization onboarding | Permanent, gated (`org-apply`) |
| `bootstrap/` | Dedicated state backend, GitHub OIDC trust, management `gha-plan` and `gha-apply`, and their matching roles in network, prod, security and log-archive | Retained, operator-applied |
| `terraform/` | Audit, detective controls, org-wide Config and its aggregator, Firewall Manager, the WAF log bucket, identity and budgets | Retained baseline, gated (`org-apply`) |
| `observability/` | CloudWatch OAM links, central alarms, the ops-alarms topic and security findings routing | Retained baseline |
| `network/` | Shared TGW, inspection VPC, firewall, NAT, endpoints, network logs and the ingress edge (ALB, WAF, certificate, DNS) | Temporary, hourly billing |
| `workload/` | Private prod VPC, EKS, RDS, backup, EC2 defaults, golden AMI pipeline and SSM patching | Temporary, hourly billing |
| `delivery/` | release-guard support in prod: GitHub OIDC publish and promote roles, ECR repositories, the deployments table and IRSA roles | Temporary, destroyed first by `destroy.yml` |
| `compute/` | Hardened management instance from the golden AMI, SSM-only access | Temporary, destroyed first |
| `secrets/` | Metadata-only scan-target roles for the secrets scanner in every member account | Retained, near zero cost |
| `incident/` | Forensics target roles in prod, the incident alarm reader in shared-services and the n8n image mirror. The runbook, its finding routing and the responder deploy from their companion repositories in landing-zone mode | Retained; the responder is temporary |
| `standby/` | us-west-2 warm standby: multi-region KMS, encrypted cross-region replica, Route 53 failover, promotion | Temporary, destroyed after proof |
| `uptime/` | 5-minute website check with metrics and alarms to the ops topic (shared-services) | Retained, small standing cost, deployed 2026-10-16 |
| `backup-verify/` | Retained, private landing bucket (kept through teardowns), a synthetic heartbeat producer every 6 hours, a daily freshness check and an optional stale alarm (shared-services) | Retained, small standing cost, deployed 2026-10-16 |
| `remediation/` | Tag-scoped, circuit-broken EC2 reboot Lambda (prod), dry run by default | Retained, small standing cost, deployed 2026-10-16 |

The last three are described in [standing-controls](docs/standing-controls.md) and
[ADR-0005](docs/adr/0005-remediation-safety-model.md): deployed and smoke checked on
2026-10-16; the uptime, backup and remediation failure proofs ran 2026-10-17 (remediation
with forced alarms: dry run, reboot, cooldown, unmonitored skip and circuit breaker; then real
CPU load raised the alarm on its own and drew a dry-run notice), and ADR-0005 is accepted.
The heartbeat producer followed the same day. The stale-object alarm was proven on 2026-10-30: the heartbeat was paused, the alarm raised at 41.1 hours and published to ops-alarms.

Phase A observability is included in this repository. Its shared-services
CloudWatch OAM sink, prod/network links, central alarms and security findings
routing are retained. The workload includes the Container Insights add-on and
IRSA configuration for a future operator-reviewed deployment; that add-on was
not part of the completed Phase C demo.

### Governance

| Control | Implementation |
|---|---|
| Audit | Organization CloudTrail and Config delivery to encrypted S3; GOVERNANCE-mode Object Lock and trail validation |
| Detection | GuardDuty with S3, EKS audit, EBS malware, RDS and Lambda plans; Security Hub central configuration with CIS 3.0, CIS 1.4.0 and FSBP on the root; Inspector, Macie, Detective and an organization Access Analyzer, all delegated to the security account with auto-enroll; AWS Config in every account through a StackSet, with an organization aggregator in the security account. High and critical GuardDuty and Security Hub findings go to the `security-findings` SNS topic, which has an email subscription and starts the forensics runbook |
| Edge | WAF web ACL on the ingress load balancer, logging every request to log-archive; Firewall Manager administered from the security account, its policy in code and off |
| Identity | Optional IAM Identity Center personas, permission boundaries and short sessions |
| Data exposure | Organization S3 policy turning on account-level Block Public Access in every account, with the `deny-public-s3` SCP as a second layer |
| Encryption | Customer-managed KMS keys with rotation and scoped service policies |
| Root use | Management password policy and EventBridge root-use alerting |
| Cost | Monthly budget; optional Cost Anomaly Detection monitor |

Optional integrations are controlled by Terraform variables. They must not be
reported as deployed merely because their definitions exist.

### Inspected network

The network account hosts the `10.0.0.0/16` inspection VPC. RAM shares the Transit
Gateway with the organization; prod attaches through explicit acceptance. Separate
spoke and inspection route tables route internet egress and return traffic through
Network Firewall and the hub NAT. The demo inspection path uses one availability
zone and is not a production availability design.

Two more public subnets, `10.0.50.0/24` and `10.0.51.0/24`, hold the ingress
load balancer. It answers HTTPS at `lz-ingress.jordandesigns.io` with a fixed
response, redirects HTTP, and has no targets, so nothing sits behind the edge.
The certificate validates through the management account's hosted zone, where
the CI role may change only that hostname's records.

The source allowlist now defaults to AWS and Cognito domains. The prod source CIDR
is included in firewall HOME_NET. Hub interface endpoints, an S3 gateway endpoint,
VPC flow logs and firewall flow/alert logs support private access and investigation.

### Private reference workload

| Component | Implementation |
|---|---|
| VPC | `10.3.0.0/16`, private subnets, no local IGW or NAT; TGW inspection route |
| Access | Prod's own interface endpoints for ECR, STS, EC2, ELB, Logs, Monitoring, EKS, SSM and Secrets Manager; S3 gateway endpoint |
| EKS | Private API, encrypted secrets, IRSA and two AL2023 managed nodes |
| PostgreSQL | Encrypted private Multi-AZ RDS with a managed secret; app-to-DB security group access on port 5432 and data subnet NACL |
| Backup | Daily local AWS Backup and Vault Lock with a demo grace period; cross-region copy requires explicit region approval and opt-in |
| Supply chain | Immutable ECR tags, scanning, pull-through cache, Inspector and an on-demand Image Builder pipeline |
| Compute baseline | EBS default encryption on a CMK, IMDSv2 defaults, node launch template, STIG + `cis_baseline` golden AMI, SSM patch baseline; see [compute baseline](docs/compute-baseline.md) |

The deployed node group uses the standard AL2023 EKS image, which stays the node
image by design. The golden AMI is for standalone instances: one was built and
tested in the 2026-10-06 session and deleted at teardown. No application
has been deployed to prove the permitted app-to-database path.

## Infra pipeline

The hourly roots (network, workload, delivery) build and tear down through CI.
Design and the live proof are in [ADR-0004](docs/adr/0004-gated-infra-pipeline.md).

| Workflow | Trigger | What it does |
|---|---|---|
| `guardrails.yml` | Pull request | Static gates on every root; credentialed plan for accounts, governance and network, and for workload and delivery when their upstream state is live, using the read-only `gha-plan` roles |
| `apply-governance.yml` | Push to main on `accounts/` or `terraform/`, or dispatch | accounts then governance, each replaying its saved plan behind the `org-apply` environment, then a second plan that must be empty. Not tied to `HOURLY_STACK_ENABLED`, since these roots are persistent |
| `apply.yml` | Push to main on those roots, or dispatch | Only when `HOURLY_STACK_ENABLED` is `true`. network, workload, delivery in order, each replaying its reviewed saved plan behind the `prod-apply` environment; then replans all three and fails if a second plan is not empty |
| `destroy.yml` | Dispatch, main only | delivery, workload, network, each behind the `destroy` environment and followed by the hourly-resource check |
| `ttl-guard.yml` | Hourly schedule, or dispatch | Read-only check that fails while network or workload holds anything hourly. Best effort: GitHub may delay or drop scheduled runs |

Bring the stack up and down (reviewer approves each root at its gate):

```bash
gh variable set HOURLY_STACK_ENABLED --repo jordann6/aws-landing-zone --body true
gh workflow run apply.yml --repo jordann6/aws-landing-zone --ref main
# prove, then
gh workflow run destroy.yml --repo jordann6/aws-landing-zone --ref main
gh variable set HOURLY_STACK_ENABLED --repo jordann6/aws-landing-zone --body false
```

The stack costs about $1.20 an hour and the workload apply takes about 28
minutes. Finish the teardown before 05:00 UTC, when the workload backup plan
writes into a Vault Lock vault whose recovery points block its deletion for 7
days. Check that vault for recovery points before dispatching the destroy.

Inputs come from upstream remote state (account ids, Organization ARN, Transit
Gateway id), so CI needs no var files. The member account role is chosen by an
ephemeral `ci_stage` variable that platform-guardrails sets per job; unset, it
falls back to `OrganizationAccountAccessRole`. The account EBS encryption default
is guarded by a `removed` block, so no `terraform state rm` is needed before a
destroy.

### Local fallback

An operator can still plan and apply locally with reviewed saved plans.
`phase-c.tfvars.json` is optional now; an explicitly set variable still wins over
the state-sourced value. The private input exporter reads existing account and
network state:

```bash
python3 scripts/prepare-workload-inputs.py --workload
terraform -chdir=workload fmt -check
terraform -chdir=workload validate
terraform -chdir=workload plan -var-file=phase-c.tfvars.json -out=tfplan -input=false
terraform -chdir=workload show tfplan
```

The exporter requires the deployed network. Generated inputs, state and saved
plans stay private and gitignored. Its previous filename remains a compatibility
entry point. A saved plan must match the intended operation and current state
before an operator applies it.

Guardrail verification scripts check the organization structure, logging and
selected live deny behavior. They do not measure RDS failover or prove application
traffic. The state-based `scripts/verify-teardown.sh` is a supplemental check;
completion requires live inventory checks too, as described in the runbook.

Destroy **delivery, then workload, then network** (the order `destroy.yml`
uses). Do not use general `make destroy` for
this completion path because it also removes governance and audit buckets. Retain
the audit history and observability foundation. An expired compliance lock with
recovery points can block backup deletion until retention ends. KMS deletion
windows, Secrets Manager recovery windows, retained storage and baseline services
can leave residual charges after the hourly layers are gone. Check billing after
the reporting data catches up.

## Drift detection

A gated apply proves the code and the cloud agreed at merge time. It says nothing
about a console change made afterward. `drift.yml` runs the shared
[`tf-drift.yml`](https://github.com/jordann6/platform-guardrails#drift-detection)
on `accounts/` daily at 13:17 UTC and on dispatch: a `plan -refresh-only
-detailed-exitcode` with the read-only `gha-plan` role and `-lock=false`, so it
never writes state or holds the lock. Drift opens one `drift` issue listing each
changed resource and attribute name (never values), later runs update it, and the
first clean run closes it.

| Run | Result |
|---|---|
| [Baseline](https://github.com/jordann6/aws-landing-zone/actions/runs/40344631473) | Clean |
| [Sandbox OU `Owner` tag set to `drift-test` by hand](https://github.com/jordann6/aws-landing-zone/actions/runs/40344972201) | Failed, opened [#40](https://github.com/jordann6/aws-landing-zone/issues/40): `aws_organizations_organizational_unit.sandbox (update): tags, tags_all` |
| [Tag reverted](https://github.com/jordann6/aws-landing-zone/actions/runs/40345147735) | Clean, closed #40 |

Two things broke on the way:

1. **A required variable lives in a gitignored file.** `org_email_domain` is in
   `accounts/terraform.tfvars`, so the first run stopped on `No value for required
   variable`. platform-guardrails v1.8.1 added an optional `TF_VARS` secret, written
   to the runner's temp directory with mode 600 and passed with `-var-file`; this
   repo stores the file as `ACCOUNTS_TFVARS`.
2. **One resource needed a read the role did not have.** `gha-plan` could refresh
   all 40 Organizations resources but not `aws_ram_sharing_with_organization`,
   whose refresh reads the RAM service-linked role. bootstrap granted
   `iam:GetRole` on that one role only.

Only `accounts/` is checked. The other retained roots (governance, observability,
secrets, uptime, backup-verify, remediation) reach member accounts through
`OrganizationAccountAccessRole`, which `gha-plan` cannot assume. Covering them
needs a read role in each member account, which is a deliberate limit for now.

## State backend

Every root keeps state in a dedicated bucket that `bootstrap/state_backend.tf`
owns ([ADR-0003](docs/adr/0003-dedicated-state-backend.md)), under
`aws-landing-zone/<root>.tfstate`.

| Control | Implementation |
|---|---|
| Cannot be deleted by a plan | `lifecycle { prevent_destroy = true }` on the bucket and the CMK |
| Recoverable history | Versioning; noncurrent versions expire only beyond the newest 20 and after 90 days; incomplete uploads abort after 7 days |
| Encrypted under a key this repo controls | SSE-KMS on a rotated CMK with bucket keys; every backend sets `kms_key_id`, and the bucket policy refuses SSE-S3 uploads |
| Never public, never plaintext in transit | All four public access blocks, `BucketOwnerEnforced`, and a bucket policy denying non-TLS and TLS below 1.2 |
| No concurrent writers | `use_lockfile = true` (S3 lock object, no DynamoDB table) |

The CI roles get the bucket prefix and the CMK only through S3
(`kms:ViaService`). Migration from the legacy shared bucket is
`scripts/migrate-state-backend.sh phase1|phase2`; it never deletes the legacy
objects.

## Validation and CI

CI runs the shared [platform-guardrails](https://github.com/jordann6/platform-guardrails)
static gates (gitleaks, fmt/validate, tflint, Checkov, Trivy, conftest OPA) on
every root except `standby/`, and a `python_tests` job runs the standing-control unit
tests. OPA checks required tags and CostCenter on every root. On `accounts/` it
also checks the organization itself (SCPs per target, the root SCPs, the region
exemptions, the account map) and the SCP JSON in `accounts/policies/`, and a
`policy_selftest` job breaks copies of the real `accounts/` seven ways and
requires the exact rule that catches each. Run it locally with `make policy`;
see [ADR-0008](docs/adr/0008-org-policy-gate.md). A repo-local Infracost workflow gates
network, workload, delivery and observability changes at a $50/month increase, with an explicit
`cost-approved` PR label override. It runs before the PR report, rejects missing
cost estimates, and stores each root's report separately. Hosted Infracost
policy enforcement is disabled because its example tagging rules conflict with
the organization's tag policy. Pricing estimates still use the Infracost API.

The credentialed plan, gated apply, gated destroy and TTL guard are live for the
network, workload and delivery roots, and the credentialed plan and gated apply
for the accounts and governance roots; see [Infra pipeline](#infra-pipeline). A
daily drift check runs on `accounts/`; see [Drift detection](#drift-detection). CI
authenticates by GitHub OIDC with the immutable repository subject, into
management `gha-plan` or `gha-apply`, which each chain into exactly one matching
role in the member accounts. The bootstrap and observability roots stay
operator-applied, and bootstrap owns the CI roles, so CI can never rewrite its
own trust.

## What changes at production scale

- **Control Tower and the Landing Zone Accelerator at the base,** keeping only
  the custom SCPs, the inspection design and the paved-road modules on top.
  Account Factory for Terraform replaces the account map.
- **An external identity provider.** Entra ID or Okta signs users in over SAML
  and provisions groups into Identity Center over SCIM, with break-glass kept
  outside it. [Access model](docs/access-model.md#external-identity-provider-production-design).
- **Hybrid connectivity.** Direct Connect through a Direct Connect gateway on the
  Transit Gateway, with a Site-to-Site VPN as failover and on-premises traffic
  inspected by the same firewall. [ADR-0006](docs/adr/0006-hybrid-connectivity.md).
- **Firewall Manager on,** so every load balancer in Workloads and
  Infrastructure gets the baseline web ACL instead of one managed by hand.
- **Scheduled detection tests.** Run the lab scenarios on a schedule, alert when a
  time-to-detection regresses, and ticket any detection that returns `none`.
- **A multi-AZ inspection path.** The demo firewall and NAT sit in one
  availability zone.
- **Separate reviewers.** One maintainer approves every gate here.
- **An AWS-side backstop for forgotten stacks,** such as a Budgets action or an
  EventBridge schedule, instead of relying on GitHub's cron.
- **A deployed application,** to prove the app-to-database path and end-to-end
  firewall traffic, neither of which is demonstrated yet.
- **Cross-region backup copy,** which is disabled in the demo.

## Documentation

- [Completion runbook](docs/completion.md): completed teardown, verification and closeout steps.
- [Separate security cleanup](docs/security-cleanup.md): retired state-history cleanup without redeploying the gateway.
- [Secrets lifecycle](docs/secrets-lifecycle.md): metadata-only scanner roles in every member account, ninety-day credential alarms and the live proof.
- [Incident response](docs/incident-response.md): forensics runbook and responder in the org, the live proofs, the bugs they found and what is unproven.
- [Warm standby](docs/warm-standby-design.md): the us-west-2 design and cost gate, with the live result and teardown lessons.
- [S2 security services](docs/s2-security-services.md): GuardDuty, Security Hub, Inspector, Macie, Access Analyzer and Block Public Access, the lab attacks that tested them, what broke and what is still open.
- [Security Hub central configuration](docs/adr/0012-securityhub-central-configuration.md) and [organization S3 Block Public Access](docs/adr/0013-org-s3-block-public-access.md): the two S2 decisions.
- [Compute baseline](docs/compute-baseline.md): guardrails, golden AMI, patching, management instance and their proofs.
- [CIS mapping](docs/cis-mapping.md): controls mapped to resources and policies, with scope limitations.
- [Access model](docs/access-model.md): personas, account scope and permissions, and the external IdP federation design.
- [Data tier](docs/data-tier.md): segmentation, backup policy and availability design; proof limits are explicit.
- [State backend decision](docs/adr/0003-dedicated-state-backend.md): dedicated, KMS-encrypted backend instead of the shared bucket.
- [Gated infra pipeline](docs/adr/0004-gated-infra-pipeline.md): split plan and apply identities across accounts, reviewed-plan replay, second-plan check, the live proof and the two defects it caught, plus the addendum moving the governance roots behind the gate.
- [Org policy gate](docs/adr/0008-org-policy-gate.md): OPA over the accounts root and the SCP JSON on every pull request, the shared and org-specific rules, and the mutation proofs.
- [Hybrid connectivity](docs/adr/0006-hybrid-connectivity.md): Direct Connect with VPN failover on the Transit Gateway, path preference, inspection and cost, designed and not built.
- [Architecture decision](docs/accelerator-vs-bespoke.md): bespoke Terraform versus Control Tower and Landing Zone Accelerator.
- [Overview diagram source](docs/overview.py) and [full diagram source](docs/diagram.py): official AWS icons via the mingrammer `diagrams` library. Regenerate with `python3 docs/diagram.py` after installing `diagrams` and Graphviz.
