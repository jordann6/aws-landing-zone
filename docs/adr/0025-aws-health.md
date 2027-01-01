# ADR-0025: AWS Health events and organizational view

- **Status:** proposed (S1b)
- **Date:** 2026-12-15

## Context

Scheduled changes (instance retirements, certificate and API deprecations), account
notifications and service issues were not routed anywhere. AWS Health also offers an
organizational view that aggregates events across every account.

The organizational view APIs (`DescribeHealthServiceStatusForOrganization`,
`EnableHealthServiceAccessForOrganization` and the org event calls) require a Business,
Enterprise On-Ramp or Enterprise support plan. A read-only check on this organization's
management account, `aws support describe-severity-levels`, returns
`SubscriptionRequiredException`, and so does the Health organization status call. The
account is on a Basic plan, so the organizational view cannot be used today.

## Decision

- **Route events now, on any plan.** Three EventBridge rules in the security account
  match `aws.health` events by category (scheduledChange, accountNotification, issue)
  and publish to the existing `security-findings` topic, whose email subscription is
  already confirmed. The topic policy lists the three rule ARNs, and the topic key
  already lets EventBridge use it. A small input transformer sends a one-line summary
  instead of the raw event.
- **Organizational view is wired but off.** `enable_health_org_view` in `accounts/`
  (default false) adds `health.amazonaws.com` to the organization trusted access list
  and delegates it to the security account, matching the Config, GuardDuty and Security
  Hub pattern. Flip it only after the management account is on a qualifying support plan.
- **Why security, not management.** Same reasoning as the other detection services, the
  management account stays free of workloads and routing, and the rules already live in
  security.

## Consequences

- Today the rules see only events that name the security account. Member account events
  stay in their own accounts until the organizational view is on.
- Once the view is enabled, member account events reach the security account's default
  bus and the same rules route them, no rule change needed. This delivery behavior was
  not testable on this plan and is unverified.
- The org-wide enable call may also need `aws health enable-health-service-access-for-organization`
  run once from the management account, which is a CLI step outside Terraform.
- A Business support plan costs at least 29 USD a month (or 3 percent of usage), which is
  the real price of the organizational view on this account.
- The security-findings topic now carries non-security notices too, at a low volume.
