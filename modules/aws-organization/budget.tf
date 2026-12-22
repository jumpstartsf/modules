# A monthly cost budget over every account (features.billing.budget_usd). Sends
# one email when spend passes it.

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
