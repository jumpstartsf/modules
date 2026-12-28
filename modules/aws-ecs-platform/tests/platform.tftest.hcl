# The module against a mocked AWS: no account needed.

mock_provider "aws" {
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:loadbalancer/app/mock/0123456789abcdef" }
  }
  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-west-2:111111111111:regional/webacl/mock-waf/00000000-0000-0000-0000-000000000000" }
  }
}

variables {
  platform = {
    env                = "staging"
    protected          = true
    cluster            = "aws-staging-app-ecs"
    load_balancer      = "aws-staging-app-alb"
    security_group     = "aws-staging-app-alb-sg"
    container_insights = "disabled"
    waf_acl            = "aws-staging-app-waf"
    alerts_topic       = null
    access_logs        = null
    deploy_infra_role  = null
  }
  network         = { vpc_id = "vpc-0123", vpc_cidr = "10.30.0.0/16", public_subnet_ids = ["subnet-1", "subnet-2"] }
  certificate_arn = "arn:aws:acm:us-west-2:111111111111:certificate/00000000-0000-0000-0000-000000000000"
}

run "behind_cloudflare" {
  assert {
    condition     = local.rate_limit_by == "FORWARDED_IP"
    error_message = "Behind Cloudflare, the rate limit counts each visitor, not Cloudflare's own addresses."
  }
}

run "without_cloudflare" {
  variables { behind_cloudflare = false }

  assert {
    condition     = local.rate_limit_by == "IP"
    error_message = "Without Cloudflare anyone can write CF-Connecting-IP, so the rate limit uses the caller's address."
  }
}
