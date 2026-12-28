# An environment's own network, in two or more availability zones. Nothing
# connects it to another environment's.
#
# Each zone has a subnet per tier:
#
#   public    the load balancer, and containers in vpc mode. The only tier the
#             internet can reach, and only where a security group lets it in
#   private   containers in hub mode, which go out through the hub
#   data      databases and caches. No way in from the internet, and none out
#   tgw       the link to the hub, in hub mode only
#
# S3 and DynamoDB are reached directly, for free.

locals {
  n   = var.network
  hub = local.n.mode == "hub"

  # AWS names a region's zones by letter (us-west-2a) and by ID (usw2-az1).
  zone_letters = "abcdefgh"
  region_code  = split("-", data.aws_availability_zones.this.zone_ids[0])[0]
  zones        = slice(sort(data.aws_availability_zones.this.names), 0, min(local.n.azs, length(data.aws_availability_zones.this.names)))

  tiers = concat(["public", "private", "data"], local.hub ? ["tgw"] : [])

  # A quarter of the network for each tier, and an eighth of that for each zone:
  # 2,043 usable addresses a subnet in a /16. The block follows from the tier and
  # the zone's letter, so adding a zone or moving to the hub changes no address.
  subnets = merge([for t, tier in ["public", "private", "data", "tgw"] : {
    for zone in local.zones : "${tier}-${local.region_code}${substr(zone, -1, 1)}" => {
      tier = tier
      zone = zone
      cidr = cidrsubnet(local.n.cidr, 5, t * 8 + index(split("", local.zone_letters), substr(zone, -1, 1)))
    } if contains(local.tiers, tier)
  }]...)
}

# The region's ordinary zones, without Local Zones.
data "aws_availability_zones" "this" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_region" "current" {}

#trivy:ignore:AVD-AWS-0178 flow logs are a switch, features.logs.flow_logs, on from the growth scale
resource "aws_vpc" "this" {
  cidr_block           = local.n.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(var.tags, { Name = local.n.vpc })

  lifecycle {
    precondition {
      condition     = length(local.zones) == local.n.azs
      error_message = "${data.aws_region.current.region} has ${length(local.zones)} availability zones, fewer than environments.${local.n.env}.azs asks for."
    }
  }
}

# Left without rules, so nothing works by accident in the group AWS puts things
# in when they name none.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${local.n.prefix}-default-sg" })
}

# ---- Subnets -------------------------------------------------------------------

# Nothing gets a public address by default. The load balancer has its own, and a
# service in vpc mode asks for one.
resource "aws_subnet" "this" {
  for_each                = local.subnets
  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.value.zone
  cidr_block              = each.value.cidr
  map_public_ip_on_launch = false
  tags                    = merge(var.tags, { Name = "${local.n.prefix}-${each.key}-subnet", tier = each.value.tier })
}

# ---- Routes --------------------------------------------------------------------
# One table per tier. A tier reaches only what has a route below.

resource "aws_route_table" "this" {
  for_each = toset(local.tiers)
  vpc_id   = aws_vpc.this.id
  tags     = merge(var.tags, { Name = "${local.n.prefix}-${each.key}-rt" })
}

resource "aws_route_table_association" "this" {
  for_each       = local.subnets
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.this[each.value.tier].id
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${local.n.prefix}-app-igw" })
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.this["public"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_vpc_endpoint" "this" {
  for_each          = toset(["s3", "dynamodb"])
  vpc_id            = aws_vpc.this.id
  vpc_endpoint_type = "Gateway"
  service_name      = "com.amazonaws.${data.aws_region.current.region}.${each.key}"
  route_table_ids   = [for t in local.tiers : aws_route_table.this[t].id]
  tags              = merge(var.tags, { Name = "${local.n.prefix}-${each.key}-vpce" })
}

# ---- Hub mode --------------------------------------------------------------------
# The hub's account decides what this network may reach.

resource "aws_ec2_transit_gateway_vpc_attachment" "hub" {
  count              = local.hub ? 1 : 0
  transit_gateway_id = var.transit_gateway_id
  vpc_id             = aws_vpc.this.id
  subnet_ids         = [for k, s in local.subnets : aws_subnet.this[k].id if s.tier == "tgw"]
  tags               = merge(var.tags, { Name = "${local.n.prefix}-app-tgwattach" })
}

resource "aws_route" "hub" {
  count                  = local.hub ? 1 : 0
  route_table_id         = aws_route_table.this["private"].id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = var.transit_gateway_id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.hub]
}

# ---- Flow logs -------------------------------------------------------------------
# Who talked to whom, kept in the log account.

resource "aws_flow_log" "this" {
  count                    = local.n.flow_logs == null ? 0 : 1
  vpc_id                   = aws_vpc.this.id
  traffic_type             = "ALL"
  log_destination_type     = "s3"
  log_destination          = "arn:aws:s3:::${var.flow_logs_bucket}/${local.n.flow_logs.prefix}/"
  max_aggregation_interval = 600
  tags                     = merge(var.tags, { Name = "${local.n.prefix}-app-flowlog" })
}
