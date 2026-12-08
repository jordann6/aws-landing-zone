package main

# Org rules specific to this landing zone. platform-guardrails carries the
# generic AWS Organizations rules (ORG-4 SCP count per target, ORG-5 unattached
# SCP); these encode decisions this org made, so they live with the org.
#
# tf-ci loads this directory next to the shared suite for every static job, so
# every rule is guarded on the accounts root (the one that declares
# aws_organizations_organization). The other twelve roots get nothing from here.
#
# Reuses resources, blocks_of and attached_policy / attachment_target from the
# shared suite, which tf-ci always loads with it at the pinned guardrails_ref.

import rego.v1

lz_org_root if {
	some r in resources
	r.type == "aws_organizations_organization"
}

lz_locals contains l if {
	some file in input
	some l in blocks_of(file.contents.locals)
}

ou_resources contains r.name if {
	some r in resources
	r.type == "aws_organizations_organizational_unit"
}

# --- ORG-1: account vending map -------------------------------------------------
#
# Every account is one entry in local.accounts (accounts.tf). An entry has to
# land in a declared OU, never the Suspended OU (that is the freeze, not a
# home), and carry the gated and enabled switches the vended_accounts filter
# reads. A missing switch does not error in Terraform: the filter expression
# fails at plan, or worse, a typo'd key silently reads as null.

vending_entries contains [name, entry] if {
	lz_org_root
	some l in lz_locals
	is_object(l.accounts)
	some name, entry in l.accounts
}

ou_ref(s) := name if {
	is_string(s)
	m := regex.find_all_string_submatch_n(`^\$\{aws_organizations_organizational_unit\.([A-Za-z0-9_-]+)\.id\}$`, s, 1)
	name := m[0][1]
}

frozen_ous := {"suspended"}

deny contains msg if {
	some [name, entry] in vending_entries
	not ou_ref(object.get(entry, "ou", null))
	msg := sprintf("[ORG-1] local.accounts[%q] has ou %v, which is not a reference to an aws_organizations_organizational_unit declared in this root.", [name, object.get(entry, "ou", null)])
}

deny contains msg if {
	some [name, entry] in vending_entries
	ou := ou_ref(entry.ou)
	not ou in ou_resources
	msg := sprintf("[ORG-1] local.accounts[%q] lands in OU %q, which is not declared in this root.", [name, ou])
}

deny contains msg if {
	some [name, entry] in vending_entries
	ou := ou_ref(entry.ou)
	ou in frozen_ous
	msg := sprintf("[ORG-1] local.accounts[%q] is vended into the %q OU, whose deny-all SCP freezes it on arrival. Move accounts there by hand to retire them, never through the vending map.", [name, ou])
}

deny contains msg if {
	some [name, entry] in vending_entries
	not is_boolean(object.get(entry, "gated", null))
	msg := sprintf("[ORG-1] local.accounts[%q] must set gated to true or false (full_account_set reads it).", [name])
}

deny contains msg if {
	some [name, entry] in vending_entries
	not switch_value(object.get(entry, "enabled", null))
	msg := sprintf("[ORG-1] local.accounts[%q] must set enabled to a boolean or a var.* reference.", [name])
}

switch_value(v) if {
	is_boolean(v)
}

switch_value(v) if {
	is_string(v)
	regex.match(`^\$\{var\.[A-Za-z0-9_]+\}$`, v)
}

# --- ORG-2: root guardrails ------------------------------------------------------
#
# The four SCPs every member account must inherit. Each has to be attached to
# the org root, not an OU: an OU attachment leaves every account outside that
# OU unguarded and still reads as "attached" in a review.

required_root_scps := {"deny_leave_org", "deny_root_user", "deny_disable_detective", "deny_public_s3"}

root_target(t) if {
	regex.match(`^aws_organizations_organization\.[A-Za-z0-9_-]+\.roots\[0\]\.id$`, t)
}

root_attached contains name if {
	some r in resources
	r.type == "aws_organizations_policy_attachment"
	name := attached_policy(r.body)
	root_target(attachment_target(r.body))
}

deny contains msg if {
	lz_org_root
	some name in required_root_scps
	not name in root_attached
	msg := sprintf("[ORG-2] aws_organizations_policy.%s is not attached to the org root. Every member account must inherit it; an OU attachment leaves the other OUs unguarded.", [name])
}

# --- ORG-3: region lockdown can never lock out the org ----------------------------
#
# region-lockdown denies everything outside allowed_regions except
# local.region_exempt_actions. Drop iam, organizations, sts or support from the
# exemptions and every member account loses its global control plane, the
# break-glass AssumeRole included, the moment the SCP updates. An empty
# allowed_regions denies every regional call in every locked OU.

required_exempt_actions := {"iam:*", "organizations:*", "sts:*", "support:*"}

region_lockdown_declared if {
	some r in resources
	r.type == "aws_organizations_policy"
	r.name == "region_lockdown"
}

exempt_actions contains a if {
	some l in lz_locals
	some a in l.region_exempt_actions
}

deny contains msg if {
	lz_org_root
	region_lockdown_declared
	missing := required_exempt_actions - exempt_actions
	count(missing) > 0
	msg := sprintf("[ORG-3] local.region_exempt_actions is missing %v. Without them region-lockdown cuts every member account off from IAM, Organizations, STS (break-glass AssumeRole included) and Support.", [sort(missing)])
}

allowed_regions_default := d if {
	some file in input
	some v in blocks_of(file.contents.variable.allowed_regions)
	d := v["default"]
}

deny contains msg if {
	lz_org_root
	region_lockdown_declared
	not allowed_regions_nonempty
	msg := "[ORG-3] variable allowed_regions must default to a non-empty list of regions. Empty, region-lockdown denies every regional call in every OU it is attached to."
}

allowed_regions_nonempty if {
	is_array(allowed_regions_default)
	count(allowed_regions_default) > 0
}
