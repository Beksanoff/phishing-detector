# The load balancer's group and the rules around it; the other groups are in infra/platform.

# CloudFront makes this group in our VPC together with the first VPC origin, so it can be looked up only after that.
# AWS calls the name a pattern, hence the star.
data "aws_security_group" "cloudfront" {
  vpc_id = local.platform.vpc_id

  filter {
    name   = "group-name"
    values = ["CloudFront-VPCOrigins-Service-SG*"]
  }

  depends_on = [aws_cloudfront_vpc_origin.alb]
}

resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-alb"
  description = "Internal load balancer"
  vpc_id      = local.platform.vpc_id

  tags = { Name = "${var.name_prefix}-alb" }
}

locals {
  # Everything that goes into the load balancer or out of it. CloudFront gets port 443 only, the api port 8080 only.
  flows = {
    cloudfront_to_alb = { from = data.aws_security_group.cloudfront.id, to = aws_security_group.alb.id, port = 443 }
    alb_to_api        = { from = aws_security_group.alb.id, to = local.platform.security_group_ids.api, port = 8000 }
    api_to_alb        = { from = local.platform.security_group_ids.api, to = aws_security_group.alb.id, port = 8080 }
    alb_to_detector   = { from = aws_security_group.alb.id, to = local.platform.security_group_ids.detector, port = 8080 }
  }
}

resource "aws_vpc_security_group_ingress_rule" "in" {
  for_each = local.flows

  security_group_id            = each.value.to
  referenced_security_group_id = each.value.from
  description                  = each.key
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
}

# CloudFront's own group belongs to AWS, so its side has no rule here.
resource "aws_vpc_security_group_egress_rule" "out" {
  for_each = { for name, flow in local.flows : name => flow if name != "cloudfront_to_alb" }

  security_group_id            = each.value.from
  referenced_security_group_id = each.value.to
  description                  = each.key
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
}
