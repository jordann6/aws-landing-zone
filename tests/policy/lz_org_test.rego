package lz_org_test

# Unit tests for policy/lz_org.rego. Loaded with the shared platform-guardrails
# suite (scripts/policy-selftest.sh), since the rules reuse its helpers.

import rego.v1

ids(set) := {substring(m, 1, indexof(m, "]") - 1) | some m in set}

lz_ids(set) := {i | some i in ids(set); i in {"ORG-1", "ORG-2", "ORG-3"}}

root := "${aws_organizations_organization.org.roots[0].id}"

att(policy) := [{"policy_id": sprintf("${aws_organizations_policy.%s.id}", [policy]), "target_id": root}]

pol(name) := [{"name": name, "content": "{}"}]

# A minimal accounts root that satisfies ORG-1..3.
base_resources := {
	"aws_organizations_organization": {"org": [{"feature_set": "ALL"}]},
	"aws_organizations_organizational_unit": {
		"sandbox": [{"name": "Sandbox"}],
		"suspended": [{"name": "Suspended"}],
	},
	"aws_organizations_policy": {
		"deny_leave_org": pol("a"), "deny_root_user": pol("b"),
		"deny_disable_detective": pol("c"), "deny_public_s3": pol("d"),
		"region_lockdown": pol("e"),
	},
	"aws_organizations_policy_attachment": {
		"root_deny_leave_org": att("deny_leave_org"),
		"root_deny_root_user": att("deny_root_user"),
		"root_deny_disable_detective": att("deny_disable_detective"),
		"root_deny_public_s3": att("deny_public_s3"),
		"sandbox_region_lockdown": [{"policy_id": "${aws_organizations_policy.region_lockdown.id}", "target_id": "${aws_organizations_organizational_unit.sandbox.id}"}],
	},
}

base_accounts := {
	"sandbox": {"ou": "${aws_organizations_organizational_unit.sandbox.id}", "gated": false, "enabled": true},
	"cicd": {"ou": "${aws_organizations_organizational_unit.sandbox.id}", "gated": true, "enabled": "${var.cicd_enabled}"},
}

base_exempt := ["iam:*", "organizations:*", "sts:*", "support:*", "route53:*"]

root_input(res, accounts, exempt, regions) := [{"path": "accounts/main.tf", "contents": {
	"resource": res,
	"locals": [{"accounts": accounts}, {"region_exempt_actions": exempt}],
	"variable": {"allowed_regions": [{"default": regions}]},
}}]

base := root_input(base_resources, base_accounts, base_exempt, ["us-east-1"])

test_base_is_clean if {
	count(lz_ids(data.main.deny)) == 0 with input as base
}

test_non_org_root_is_silent if {
	inp := [{"path": "x.tf", "contents": {"locals": [{"accounts": {"x": {"ou": "nope"}}}]}}]
	count(lz_ids(data.main.deny)) == 0 with input as inp
}

test_org1_undeclared_ou if {
	acc := object.union(base_accounts, {"dev": {"ou": "${aws_organizations_organizational_unit.dev.id}", "gated": true, "enabled": true}})
	lz_ids(data.main.deny) == {"ORG-1"} with input as root_input(base_resources, acc, base_exempt, ["us-east-1"])
}

test_org1_suspended_ou if {
	acc := object.union(base_accounts, {"sandbox": {"ou": "${aws_organizations_organizational_unit.suspended.id}", "gated": false, "enabled": true}})
	lz_ids(data.main.deny) == {"ORG-1"} with input as root_input(base_resources, acc, base_exempt, ["us-east-1"])
}

test_org1_literal_ou if {
	acc := object.union(base_accounts, {"sandbox": {"ou": "ou-abcd-1234", "gated": false, "enabled": true}})
	lz_ids(data.main.deny) == {"ORG-1"} with input as root_input(base_resources, acc, base_exempt, ["us-east-1"])
}

test_org1_missing_gated if {
	acc := json.remove(base_accounts, ["sandbox/gated"])
	lz_ids(data.main.deny) == {"ORG-1"} with input as root_input(base_resources, acc, base_exempt, ["us-east-1"])
}

test_org1_missing_enabled if {
	acc := json.remove(base_accounts, ["sandbox/enabled"])
	lz_ids(data.main.deny) == {"ORG-1"} with input as root_input(base_resources, acc, base_exempt, ["us-east-1"])
}

test_org2_missing_root_attachment if {
	res := json.remove(base_resources, ["aws_organizations_policy_attachment/root_deny_public_s3"])
	lz_ids(data.main.deny) == {"ORG-2"} with input as root_input(res, base_accounts, base_exempt, ["us-east-1"])
}

# Attached, but to an OU instead of the root, still fails.
test_org2_ou_attachment_is_not_root if {
	res := json.patch(base_resources, [{
		"op": "replace",
		"path": "/aws_organizations_policy_attachment/root_deny_root_user/0/target_id",
		"value": "${aws_organizations_organizational_unit.sandbox.id}",
	}])
	lz_ids(data.main.deny) == {"ORG-2"} with input as root_input(res, base_accounts, base_exempt, ["us-east-1"])
}

test_org3_missing_exemption if {
	lz_ids(data.main.deny) == {"ORG-3"} with input as root_input(base_resources, base_accounts, ["iam:*", "organizations:*", "support:*"], ["us-east-1"])
}

test_org3_missing_exemption_local if {
	inp := [{"path": "accounts/main.tf", "contents": {
		"resource": base_resources,
		"locals": [{"accounts": base_accounts}],
		"variable": {"allowed_regions": [{"default": ["us-east-1"]}]},
	}}]
	lz_ids(data.main.deny) == {"ORG-3"} with input as inp
}

test_org3_empty_regions if {
	lz_ids(data.main.deny) == {"ORG-3"} with input as root_input(base_resources, base_accounts, base_exempt, [])
}
