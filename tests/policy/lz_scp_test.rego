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
