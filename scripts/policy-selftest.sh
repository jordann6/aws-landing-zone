#!/usr/bin/env bash
# Proves the org policy gate against this repo's real accounts/ root, not a toy.
#
#   1. Rego unit tests (tests/policy) with the shared suite loaded.
#   2. The real accounts/ HCL and accounts/policies JSON come back clean.
#   3. Mutation proofs: copy accounts/, break one thing the way a real PR would,
#      and require the EXACT set of rule IDs that should catch it. A rule that
#      goes silent fails here by name.
#
# Usage: scripts/policy-selftest.sh [path/to/platform-guardrails/policy]
# Default is .guardrails-src/policy, which CI and `make policy` check out at the
# pinned guardrails_ref.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
pg="${1:-.guardrails-src/policy}"
if [[ ! -d "$pg" ]]; then
	echo "shared policy not found at $pg (run make policy, or pass the path)"
	exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

# "deny ID warn ID ..." for a conftest JSON report. Unprefixed messages show as
# NO-ID so they cannot hide.
#
# One warning is expected and dropped by name: ORG-5 on
# aws_organizations_policy.sandbox_over_budget, which is unattached on purpose
# because the Sandbox budget action owns its attachment (ADR-0009). Any other
# unattached SCP still reports ORG-5.
ids() {
	jq -r '
		def id: ([capture("^\\[(?<id>[A-Z]+-[0-9]+)\\]").id][0] // "NO-ID");
		def expected: test("^\\[ORG-5\\] .*aws_organizations_policy\\.sandbox_over_budget ");
		[.[] | ((.failures // [])[] | "deny " + (.msg | id)), ((.warnings // [])[] | select(.msg | expected | not) | "warn " + (.msg | id))]
		| unique | join(" ")
	'
}

# check NAME "WANT" conftest-args...
check() {
	local name="$1" want="$2" report got
	shift 2
	report="$(conftest test -o json "$@" 2>&1 || true)"
	if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$report"; then
		echo "FAIL: $name (conftest did not produce a report)"
		echo "$report"
		failures=$((failures + 1))
		return
	fi
	got="$(ids <<<"$report")"
	if [[ "$got" != "$want" ]]; then
		echo "FAIL: $name"
		echo "  want: ${want:-<none>}"
		echo "  got:  ${got:-<none>}"
		failures=$((failures + 1))
	else
		echo "ok: $name (${want:-clean})"
	fi
}

hcl() { check "$1" "$2" --parser hcl2 --combine --policy "$pg" --policy policy "$3"/*.tf; }
scp() { check "$1" "$2" --parser json --namespace scp --policy "$pg" --policy policy "${@:4}" "$3"/*.json; }

# mutate NAME: fresh copy of accounts/ at $work/NAME, path printed.
mutate() {
	rm -rf "${work:?}/$1"
	cp -R accounts "$work/$1"
	rm -rf "$work/$1/.terraform"
	echo "$work/$1"
}

# drop_block FILE TYPE NAME: delete one resource block, as a PR would.
drop_block() {
	python3 - "$1" "$2" "$3" <<'EOF'
import re, sys
path, rtype, name = sys.argv[1:]
src = open(path).read()
pat = re.compile(r'resource "%s" "%s" \{.*?\n\}\n' % (re.escape(rtype), re.escape(name)), re.S)
new, n = pat.subn("", src, count=1)
if n != 1:
    sys.exit(f"block {rtype}.{name} not found in {path}")
open(path, "w").write(new)
EOF
}

# replace FILE OLD NEW: literal, exactly once, or the proof is void.
replace() {
	python3 - "$@" <<'EOF'
import sys
path, old, new = sys.argv[1:]
src = open(path).read()
if src.count(old) != 1:
    sys.exit(f"expected exactly one {old!r} in {path}, found {src.count(old)}")
open(path, "w").write(src.replace(old, new))
EOF
}

echo "--> Rego unit tests"
if ! conftest verify --policy "$pg" --policy policy --policy tests/policy; then
	echo "FAIL: Rego unit tests"
	failures=$((failures + 1))
fi

echo "--> real accounts/ root"
hcl "accounts/ HCL is clean" "" accounts
scp "accounts/policies JSON is clean with the allowlist" "" accounts/policies --data policy

echo "--> mutation proofs"
d="$(mutate drop-leave-org)"
drop_block "$d/scps.tf" aws_organizations_policy_attachment root_deny_leave_org
hcl "dropping root_deny_leave_org" "deny ORG-2 warn ORG-5" "$d"

d="$(mutate sixth-root-scp)"
cat >>"$d/scps.tf" <<'EOF'

resource "aws_organizations_policy_attachment" "root_region_lockdown" {
  policy_id = aws_organizations_policy.region_lockdown.id
  target_id = aws_organizations_organization.org.roots[0].id
}
EOF
hcl "a sixth SCP on the root" "deny ORG-4" "$d"

d="$(mutate drop-sts)"
replace "$d/scps.tf" '"sts:*", ' ''
hcl "dropping sts:* from the region exemptions" "deny ORG-3" "$d"

d="$(mutate empty-regions)"
replace "$d/variables.tf" 'default     = ["us-east-1"]' 'default     = []'
hcl "an empty allowed_regions default" "deny ORG-3" "$d"

d="$(mutate vend-into-suspended)"
replace "$d/accounts.tf" 'sandbox = { ou = aws_organizations_organizational_unit.sandbox.id' 'sandbox = { ou = aws_organizations_organizational_unit.suspended.id'
hcl "vending an account into the Suspended OU" "deny ORG-1" "$d"

d="$(mutate drop-trail-guard)"
jq '.Statement |= map(select(.Sid != "DenyCloudTrailTampering"))' accounts/policies/deny-disable-detective.json >"$d/policies/deny-disable-detective.json"
scp "dropping DenyCloudTrailTampering" "deny SCP-3" "$d/policies" --data policy

scp "the Suspended OU freeze without the allowlist" "deny SCP-2" accounts/policies

d="$(mutate over-budget-terminate)"
jq '.Statement[0].Action += ["ec2:TerminateInstances"]' accounts/policies/sandbox-over-budget.json >"$d/policies/sandbox-over-budget.json"
scp "the over-budget SCP denying teardown" "deny SCP-4" "$d/policies" --data policy

d="$(mutate over-budget-no-break-glass)"
jq '.Statement[0] |= del(.Condition)' accounts/policies/sandbox-over-budget.json >"$d/policies/sandbox-over-budget.json"
scp "the over-budget SCP without a break-glass exemption" "deny SCP-4" "$d/policies" --data policy

d="$(mutate tag-policy-dataclassification)"
jq '.tags.DataClassification = {"tag_key": {"@@assign": "DataClassification"}}' accounts/policies/tag-policy.json >"$d/policies/tag-policy.json"
scp "a key outside the tag dictionary" "deny TAGPOL-1" "$d/policies" --data policy

d="$(mutate tag-policy-unenforced-project)"
jq '.tags.Project |= del(.enforced_for)' accounts/policies/tag-policy.json >"$d/policies/tag-policy.json"
scp "Project no longer enforced" "deny TAGPOL-1" "$d/policies" --data policy

if [[ "$failures" -gt 0 ]]; then
	echo "$failures policy self-test check(s) failed"
	exit 1
fi
echo "all policy self-test checks passed"
