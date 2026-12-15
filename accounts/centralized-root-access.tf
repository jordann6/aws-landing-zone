# Centralized root access for member accounts (ADR-0018). With both features on,
# member accounts can have their root credentials deleted and root-only tasks run
# through short-lived privileged sessions started from the management account.
# Turning this on does not remove any existing root credential. That cleanup is a
# manual follow-up listed in the ADR.
resource "aws_iam_organizations_features" "root_access" {
  enabled_features = [
    "RootCredentialsManagement",
    "RootSessions",
  ]

  # Trusted access for iam.amazonaws.com is added in organization.tf.
  depends_on = [aws_organizations_organization.org]
}
