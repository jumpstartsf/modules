output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = aws_vpc.this.cidr_block
}

# These wait for the routes: AWS refuses a load balancer in a network without its
# internet gateway, and a container can't fetch its image without a way out.

output "public_subnet_ids" {
  description = "For aws-ecs-platform's load balancer."
  value       = [for k, s in local.subnets : aws_subnet.this[k].id if s.tier == "public"]
  depends_on  = [aws_route.internet, aws_route_table_association.this]
}

output "task_subnet_ids" {
  description = "For aws-ecs-service: the public subnets in vpc mode, the private ones in hub mode."
  value       = [for k, s in local.subnets : aws_subnet.this[k].id if s.tier == (local.hub ? "private" : "public")]
  depends_on  = [aws_route.internet, aws_route.hub, aws_route_table_association.this]
}

output "private_subnet_ids" {
  description = "Subnets the internet can't reach. In vpc mode they have no way out either."
  value       = [for k, s in local.subnets : aws_subnet.this[k].id if s.tier == "private"]
  depends_on  = [aws_route.hub, aws_route_table_association.this]
}

output "data_subnet_ids" {
  description = "For aws-postgres and aws-redis."
  value       = [for k, s in local.subnets : aws_subnet.this[k].id if s.tier == "data"]
  depends_on  = [aws_route_table_association.this]
}
