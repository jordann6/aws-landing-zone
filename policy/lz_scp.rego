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

# --- SCP-4: the Sandbox over-budget SCP (F2b) -----------------------------------
#
# The budget action attaches this SCP to the sandbox account when actual spend
# reaches the Sandbox budget, with no human in the loop. Two properties make
# that safe, and an edit can quietly lose either:
#
# - Teardown stays possible. Over budget, the fix is to stop or delete what is
#   billing, so the policy must never deny a stop, terminate or delete action.
# - Break-glass stays exempt. Every statement carries a Condition that excludes
#   the Identity Center break-glass persona, so recovery never needs an
#   Organizations change from management.

over_budget_policy if {
	some st in statements
	startswith(object.get(st, "Sid", ""), "DenyOverBudget")
}

teardown_prefixes := ["Stop", "Terminate", "Delete", "Release", "Deregister", "Detach", "Disassociate"]

denies_teardown(st) := a if {
	some a in as_set(object.get(st, "Action", []))
	verb := split(a, ":")[1]
	some p in teardown_prefixes
	startswith(verb, p)
}

denies_teardown(st) := a if {
	some a in as_set(object.get(st, "Action", []))
	endswith(a, ":*")
}

deny contains msg if {
	over_budget_policy
	some st in statements
	a := denies_teardown(st)
	msg := sprintf("[SCP-4] statement %q in the over-budget SCP denies %q. The budget action attaches this with no reviewer, so it may only block new spend; stop, terminate and delete must stay allowed.", [sid(st), a])
}

break_glass_exempt(st) if {
	some p in as_set(st.Condition.ArnNotLike["aws:PrincipalArn"])
	contains(p, "AWSReservedSSO_break-glass_")
}

deny contains msg if {
	over_budget_policy
	some st in statements
	not break_glass_exempt(st)
	msg := sprintf("[SCP-4] statement %q in the over-budget SCP has no ArnNotLike aws:PrincipalArn exemption for the AWSReservedSSO_break-glass_ persona. An auto-attached deny with no break-glass path turns an over-budget sandbox into a locked one.", [sid(st)])
}

# --- TAGPOL-1: the tag dictionary (F2b) -----------------------------------------
#
# accounts/policies/tag-policy.json matches the SCP glob, so it is read here
# too. The keys it defines must be exactly the dictionary every provider
# default_tags block sets: a key dropped from the policy stops being
# case-enforced at runtime, and a key added only to the policy is one no
# Terraform root writes. CostCenter and Project must stay enforced.

tag_dictionary := {"CostCenter", "Project", "Owner", "Environment", "ManagedBy"}

enforced_keys := {"CostCenter", "Project"}

tag_policy if is_object(input.tags)

policy_tag_keys := {k | some k, _ in input.tags}

deny contains msg if {
	tag_policy
	extra := policy_tag_keys - tag_dictionary
	count(extra) > 0
	msg := sprintf("[TAGPOL-1] the tag policy defines %v, which are not in the tag dictionary %v. Add the key to every provider default_tags block and this list, or drop it.", [sort(extra), sort(tag_dictionary)])
}

deny contains msg if {
	tag_policy
	missing := tag_dictionary - policy_tag_keys
	count(missing) > 0
	msg := sprintf("[TAGPOL-1] the tag policy is missing dictionary keys %v, so their capitalization is no longer enforced across the org.", [sort(missing)])
}

deny contains msg if {
	tag_policy
	some k in enforced_keys
	count(as_set(object.get(object.get(object.get(input.tags, k, {}), "enforced_for", {}), "@@assign", []))) == 0
	msg := sprintf("[TAGPOL-1] tag policy key %q has no enforced_for resource types. CostCenter and Project are the allocation keys and must be enforced.", [k])
}
