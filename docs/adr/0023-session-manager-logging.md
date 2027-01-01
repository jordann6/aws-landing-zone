# ADR-0023: Session Manager preferences and session logging in the prod account

- **Status:** proposed (S1b)
- **Date:** 2026-12-15

## Context

The management instance in `compute/` has no SSH key and no inbound path, so
Session Manager is the only way onto it. Until now nothing recorded what was typed in
a session, and the preferences document did not exist, so sessions never timed out.
Prod is the only account that runs compute (the `compute/` instance and the
`workload/` EKS nodes), and Session Manager preferences are per account and region.

## Decision

- **One new root, `session-manager/`, in the prod account.** It owns the
  `SSM-SessionManagerRunShell` document, a CMK, a log bucket and a log group. It has its
  own state and `prevent_destroy` on the bucket and key, so the record survives the
  hourly compute teardowns, the same stance as `backup-verify/`.
- **Two destinations.** Sessions stream to a CloudWatch log group (30 days, same as the
  other operational log groups) for search, and are written to a versioned bucket
  (365 days, then expired) for the long record. Both are encrypted with one CMK with
  rotation on. The bucket is TLS only, blocks public access, and refuses a put that
  names a different KMS key.
- **Idle timeout 15 minutes, hard cap 60 minutes.** Both are variables.
- **Run-as off by default.** Run-as needs a named OS user that exists in the golden
  image, and the image has none beyond the agent's `ssm-user`. Turning it on without
  the user breaks every session, so `run_as_default_user` stays empty until the image
  gains one.
- **Instance permissions through a managed policy.** The root outputs
  `instance_policy_arn`, and `compute/` attaches it when `session_logging_policy_arn`
  is set. The default is null, so `compute/` plans without this root deployed.

## Alternatives rejected

| Option | Why not |
| ------ | ------- |
| Put the document in `compute/` | That root is destroyed first on every teardown, which would delete the key and bucket along with the session record. |
| Log to the log-archive account bucket | The organization trail bucket is Object Lock and written by CloudTrail only. A second writer would need cross-account access from instances, which is more than a one-account demo needs. Moving the bucket there is the production step. |
| Encrypt the session channel with the CMK now | The agent calls KMS from the instance, and the prod VPC has no `kms` interface endpoint. Sessions would hang. `encrypt_session_data_with_kms` exists and is off until the endpoint lands (S1b central endpoints). |

## Consequences

- **Apply order.** Apply `session-manager/` first, then apply `compute/` with
  `session_logging_policy_arn` set to its output.
- **The document must not already exist.** A console save of preferences creates
  `SSM-SessionManagerRunShell`, and Terraform's create then fails. Check with
  `aws ssm get-document` in prod and `terraform import` if it is there.
- **Coverage gap.** Instances managed only through Default Host Management Configuration
  have no instance profile of their own, so they cannot write these logs until they
  get the policy. The EKS node role is not wired either, because nodes are reached
  through `kubectl`, not Session Manager.
- **Revisit** when the kms endpoint exists (turn on channel encryption), when the image
  has a non-root user (turn on run-as), or when a log-archive destination is wanted.
