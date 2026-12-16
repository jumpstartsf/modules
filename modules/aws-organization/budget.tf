# features.billing.budget_usd: a monthly cost budget in the management
# account. Consolidated billing makes it cover every member account. One email
# once actual spend passes the limit; the free scale sets $0.01, so any charge
# at all is noticed. Budgets without actions cost nothing.

resource "aws_budgets_budget" "org" {
  count = var.aws.budget == null ? 0 : 1

  name         = var.aws.budget.name
  budget_type  = "COST"
  limit_amount = format("%.2f", var.aws.budget.limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.aws.budget.emails
  }

  tags = var.tags
}
