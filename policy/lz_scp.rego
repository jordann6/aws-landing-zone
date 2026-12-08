package scp

# SCP-3, specific to this landing zone. Runs in tf-ci's SCP step next to the
# shared SCP-1/SCP-2 and reuses their `statements` and `as_set` helpers.
#
# CloudTrail tamper protection is a statement inside deny-disable-detective
# (DenyCloudTrailTampering), not a policy of its own, because the root is at the
# 5-SCP limit. That makes it easy to lose: an edit to the detective policy that
# drops the statement still passes every other check and leaves the org trail
# claim in the README untrue for every member account.

import rego.v1

detective_policy if {
	some st in statements
	startswith(object.get(st, "Sid", ""), "DenyDisabling")
}

required_trail_actions := {"cloudtrail:StopLogging", "cloudtrail:DeleteTrail"}

trail_guard_ok if {
	some st in statements
	st.Sid == "DenyCloudTrailTampering"
	st.Effect == "Deny"
	count(required_trail_actions - as_set(st.Action)) == 0
}

deny contains msg if {
	detective_policy
	not trail_guard_ok
	msg := sprintf(
		"[SCP-3] the detective-controls SCP must keep a Deny statement with Sid DenyCloudTrailTampering covering %v. The root is at the SCP limit, so this statement is the only CloudTrail tamper guard the member accounts inherit.",
		[sort(required_trail_actions)],
	)
}
