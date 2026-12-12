package lz_scp_test

# Unit tests for policy/lz_scp.rego (SCP-3).

import rego.v1

ids(set) := {substring(m, 1, indexof(m, "]") - 1) | some m in set}

config := {"Sid": "DenyDisablingConfig", "Effect": "Deny", "Action": ["config:StopConfigurationRecorder"], "Resource": "*"}

trail := {"Sid": "DenyCloudTrailTampering", "Effect": "Deny", "Action": ["cloudtrail:StopLogging", "cloudtrail:DeleteTrail", "cloudtrail:UpdateTrail"], "Resource": "*"}

test_detective_with_trail_guard_passes if {
	count(data.scp.deny) == 0 with input as {"Statement": [config, trail]}
}

test_detective_without_trail_guard_denies if {
	ids(data.scp.deny) == {"SCP-3"} with input as {"Statement": [config]}
}

test_trail_guard_missing_an_action_denies if {
	weak := object.union(trail, {"Action": ["cloudtrail:StopLogging"]})
	ids(data.scp.deny) == {"SCP-3"} with input as {"Statement": [config, weak]}
}

test_other_scps_are_not_checked if {
	count(data.scp.deny) == 0 with input as {"Statement": [{"Sid": "DenyLeaveOrganization", "Effect": "Deny", "Action": "organizations:LeaveOrganization", "Resource": "*"}]}
}

# --- SCP-4 ---

bg := {"ArnNotLike": {"aws:PrincipalArn": ["arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_break-glass_*"]}}

over := {"Sid": "DenyOverBudgetNewSpend", "Effect": "Deny", "Action": ["ec2:RunInstances", "rds:CreateDBInstance"], "Resource": "*", "Condition": bg}

test_over_budget_scp_passes if {
	count(data.scp.deny) == 0 with input as {"Statement": [over]}
}

test_over_budget_denying_terminate_denies if {
	bad := object.union(over, {"Action": ["ec2:RunInstances", "ec2:TerminateInstances"]})
	ids(data.scp.deny) == {"SCP-4"} with input as {"Statement": [bad]}
}

test_over_budget_service_wildcard_denies if {
	bad := object.union(over, {"Action": ["ec2:*"]})
	ids(data.scp.deny) == {"SCP-4"} with input as {"Statement": [bad]}
}

test_over_budget_without_break_glass_denies if {
	bad := object.remove(over, ["Condition"])
	ids(data.scp.deny) == {"SCP-4"} with input as {"Statement": [bad]}
}

test_real_over_budget_scp_passes if {
	count(data.scp.deny) == 0 with input as json.unmarshal(`{"Statement":[{"Sid":"DenyOverBudgetNewSpend","Effect":"Deny","Action":["ec2:RunInstances","ec2:StartInstances"],"Resource":"*","Condition":{"ArnNotLike":{"aws:PrincipalArn":["arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_break-glass_*"]}}}]}`)
}

# --- TAGPOL-1 ---

enforced := {"enforced_for": {"@@assign": ["ec2:instance"]}}

good_tags := {"tags": {
	"CostCenter": object.union({"tag_key": {"@@assign": "CostCenter"}}, enforced),
	"Project": object.union({"tag_key": {"@@assign": "Project"}}, enforced),
	"Owner": {"tag_key": {"@@assign": "Owner"}},
	"Environment": {"tag_key": {"@@assign": "Environment"}},
	"ManagedBy": {"tag_key": {"@@assign": "ManagedBy"}},
}}

test_tag_dictionary_passes if {
	count(data.scp.deny) == 0 with input as good_tags
}

test_tag_policy_extra_key_denies if {
	bad := {"tags": object.union(good_tags.tags, {"DataClassification": {"tag_key": {"@@assign": "DataClassification"}}})}
	ids(data.scp.deny) == {"TAGPOL-1"} with input as bad
}

test_tag_policy_missing_key_denies if {
	bad := {"tags": object.remove(good_tags.tags, ["ManagedBy"])}
	ids(data.scp.deny) == {"TAGPOL-1"} with input as bad
}

test_tag_policy_unenforced_project_denies if {
	bad := {"tags": object.union(object.remove(good_tags.tags, ["Project"]), {"Project": {"tag_key": {"@@assign": "Project"}}})}
	ids(data.scp.deny) == {"TAGPOL-1"} with input as bad
}
