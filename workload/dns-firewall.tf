# Route 53 Resolver DNS Firewall for the prod VPC (S1b, ADR-0017). The two AWS
# managed domain lists for malware and botnet command and control are blocked with
# an NXDOMAIN answer, and every query is logged to CloudWatch Logs next to the
# VPC flow logs. The association is per VPC in this account, not Firewall Manager,
# for the reason in ADR-0017.

variable "dns_firewall_enabled" {
  description = "Create the DNS Firewall rule group, its VPC association and DNS query logging"
  type        = bool
  default     = true
}

variable "dns_query_log_retention_days" {
  description = "CloudWatch retention for Resolver DNS query logs"
  type        = number
  default     = 14
}

variable "dns_firewall_managed_domain_lists" {
  description = "AWS managed DNS Firewall domain lists to block, by rule priority. The ids are AWS-owned and identical in every account (checked in the management and network accounts in us-east-1)."
  type = map(object({
    priority = number
    id       = string
  }))
  default = {
    malware = { priority = 100, id = "rslvr-fdl-2c46f2ecbfec4dcc" } # AWSManagedDomainsMalwareDomainList
    botnet  = { priority = 110, id = "rslvr-fdl-aa970e9eb1ca4777" } # AWSManagedDomainsBotnetCommandandControl
  }
}

resource "aws_route53_resolver_firewall_rule_group" "threat" {
  count = var.dns_firewall_enabled ? 1 : 0
  name  = "prod-threat-domains"
}

resource "aws_route53_resolver_firewall_rule" "managed" {
  for_each = var.dns_firewall_enabled ? var.dns_firewall_managed_domain_lists : {}

  name                    = "block-${each.key}"
  action                  = "BLOCK"
  block_response          = "NXDOMAIN"
  firewall_domain_list_id = each.value.id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.threat[0].id
  priority                = each.value.priority
}

resource "aws_route53_resolver_firewall_rule_group_association" "prod" {
  count = var.dns_firewall_enabled ? 1 : 0

  name                   = "prod-threat-domains"
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.threat[0].id
  vpc_id                 = aws_vpc.prod.id
  priority               = 101
}

# Fail closed, the service default, stated so a later change is a visible diff.
# If the Resolver firewall cannot evaluate a query, the query gets SERVFAIL
# instead of an unfiltered answer.
resource "aws_route53_resolver_firewall_config" "prod" {
  count              = var.dns_firewall_enabled ? 1 : 0
  resource_id        = aws_vpc.prod.id
  firewall_fail_open = "DISABLED"
}

resource "aws_cloudwatch_log_group" "dns_query" {
  #checkov:skip=CKV_AWS_338:14-day retention for a demo; a year is a production setting.
  #checkov:skip=CKV_AWS_158:CloudWatch CMK encryption is the production upgrade; demo uses the default key.
  count             = var.dns_firewall_enabled ? 1 : 0
  name              = "/vpc/prod-dns-queries"
  retention_in_days = var.dns_query_log_retention_days
}

# Query logs carry the firewall verdict (firewall_rule_action, firewall_domain_list_id),
# so one log group records both allowed lookups and blocks. Delivery needs no IAM
# role, the Resolver service writes with its own service-linked access.
resource "aws_route53_resolver_query_log_config" "prod" {
  count           = var.dns_firewall_enabled ? 1 : 0
  name            = "prod-dns-queries"
  destination_arn = aws_cloudwatch_log_group.dns_query[0].arn
}

resource "aws_route53_resolver_query_log_config_association" "prod" {
  count                        = var.dns_firewall_enabled ? 1 : 0
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.prod[0].id
  resource_id                  = aws_vpc.prod.id
}
