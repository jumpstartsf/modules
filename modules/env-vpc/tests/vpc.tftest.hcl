# The module against a mocked AWS: no account needed.

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names    = ["us-west-2a", "us-west-2b", "us-west-2c", "us-west-2d"]
      zone_ids = ["usw2-az2", "usw2-az1", "usw2-az3", "usw2-az4"]
    }
  }
  mock_data "aws_region" {
    defaults = { region = "us-west-2" }
  }
}

variables {
  network = {
    env       = "prod"
    mode      = "vpc"
    cidr      = "10.10.0.0/16"
    azs       = 3
    vpc       = "aws-prod-app-vpc"
    prefix    = "aws-prod"
    flow_logs = null
  }
}

run "a_network_per_environment" {
  assert {
    condition     = aws_vpc.this.cidr_block == "10.10.0.0/16" && aws_vpc.this.tags.Name == "aws-prod-app-vpc"
    error_message = "The network has the environment's addresses and name."
  }
  assert {
    condition = { for k, s in aws_subnet.this : s.tags.Name => s.cidr_block } == {
      aws-prod-public-usw2a-subnet  = "10.10.0.0/21"
      aws-prod-public-usw2b-subnet  = "10.10.8.0/21"
      aws-prod-public-usw2c-subnet  = "10.10.16.0/21"
      aws-prod-private-usw2a-subnet = "10.10.64.0/21"
      aws-prod-private-usw2b-subnet = "10.10.72.0/21"
      aws-prod-private-usw2c-subnet = "10.10.80.0/21"
      aws-prod-data-usw2a-subnet    = "10.10.128.0/21"
      aws-prod-data-usw2b-subnet    = "10.10.136.0/21"
      aws-prod-data-usw2c-subnet    = "10.10.144.0/21"
    }
    error_message = "Each zone has a public, a private and a data subnet, at addresses that never move."
  }
  assert {
    condition     = length(distinct([for s in aws_subnet.this : s.availability_zone])) == 3 && !anytrue([for s in aws_subnet.this : s.map_public_ip_on_launch])
    error_message = "Subnets spread over the zones, and none hands out public addresses."
  }
  assert {
    condition     = aws_route.internet.route_table_id == aws_route_table.this["public"].id && length(aws_route.hub) == 0
    error_message = "Only the public tier has a route to the internet."
  }
  assert {
    condition     = alltrue([for k, a in aws_route_table_association.this : a.route_table_id == aws_route_table.this[split("-", k)[0]].id])
    error_message = "Each subnet uses its own tier's routes."
  }
  assert {
    condition     = alltrue([for e in aws_vpc_endpoint.this : e.vpc_endpoint_type == "Gateway" && length(e.route_table_ids) == 3]) && aws_vpc_endpoint.this["s3"].service_name == "com.amazonaws.us-west-2.s3"
    error_message = "Every tier reaches S3 and DynamoDB through the free endpoints."
  }
  assert {
    condition     = length(aws_flow_log.this) == 0 && length(aws_ec2_transit_gateway_vpc_attachment.hub) == 0
    error_message = "Nothing that is billed is on by default."
  }
  assert {
    condition     = output.task_subnet_ids == output.public_subnet_ids && length(output.data_subnet_ids) == 3 && length(setintersection(output.data_subnet_ids, output.public_subnet_ids)) == 0
    error_message = "Without a NAT gateway containers run in the public subnets, and databases never do."
  }
}

run "hub_keeps_the_addresses" {
  variables {
    network = {
      env       = "prod"
      mode      = "hub"
      cidr      = "10.10.0.0/16"
      azs       = 3
      vpc       = "aws-prod-app-vpc"
      prefix    = "aws-prod"
      flow_logs = { prefix = "flow" }
    }
    transit_gateway_id = "tgw-0123456789abcdef0"
    flow_logs_bucket   = "aws-security-network-logs-111111111111-s3"
  }
  assert {
    condition     = aws_subnet.this["private-usw2b"].cidr_block == "10.10.72.0/21" && aws_subnet.this["tgw-usw2a"].cidr_block == "10.10.192.0/21" && length(aws_subnet.this) == 12
    error_message = "Moving to the hub adds subnets and changes none."
  }
  assert {
    condition     = length(aws_ec2_transit_gateway_vpc_attachment.hub[0].subnet_ids) == 3 && aws_route.hub[0].route_table_id == aws_route_table.this["private"].id && aws_route.hub[0].transit_gateway_id == "tgw-0123456789abcdef0"
    error_message = "Private subnets go out through the hub."
  }
  assert {
    condition     = output.task_subnet_ids == output.private_subnet_ids
    error_message = "Containers move to the private subnets."
  }
  assert {
    condition     = aws_flow_log.this[0].log_destination == "arn:aws:s3:::aws-security-network-logs-111111111111-s3/flow/" && aws_flow_log.this[0].traffic_type == "ALL"
    error_message = "Flow logs go where the log bucket's policy lets them."
  }
}

run "the_smallest_network" {
  command = plan
  variables {
    network = { env = "dev", mode = "vpc", cidr = "10.20.4.0/22", azs = 2, vpc = "aws-dev-app-vpc", prefix = "aws-dev", flow_logs = null }
  }
  assert {
    condition     = aws_subnet.this["public-usw2b"].cidr_block == "10.20.4.32/27" && length(aws_subnet.this) == 6
    error_message = "A /22 still gives each load balancer subnet the /27 it needs."
  }
}

run "too_small_or_one_zone" {
  command = plan
  variables {
    network = { env = "dev", mode = "vpc", cidr = "10.20.0.0/24", azs = 1, vpc = "aws-dev-app-vpc", prefix = "aws-dev", flow_logs = null }
  }
  expect_failures = [var.network]
}

run "more_zones_than_the_region_has" {
  command = plan
  variables {
    network = { env = "dev", mode = "vpc", cidr = "10.20.0.0/16", azs = 5, vpc = "aws-dev-app-vpc", prefix = "aws-dev", flow_logs = null }
  }
  expect_failures = [aws_vpc.this]
}

run "hub_and_flow_logs_need_their_ids" {
  command = plan
  variables {
    network = { env = "dev", mode = "hub", cidr = "10.20.0.0/16", azs = 2, vpc = "aws-dev-app-vpc", prefix = "aws-dev", flow_logs = { prefix = "flow" } }
  }
  expect_failures = [var.transit_gateway_id, var.flow_logs_bucket]
}
