# Internal: it has no public address. Two ways lead through it: from CloudFront's VPC origin to the api, and from the api to
# the detector. The second is here because Java keeps one address of a name for 30 s: without a balancer each api task sends
# all its mails to one detector, and the others stand idle.

resource "aws_lb" "main" {
  #checkov:skip=CKV2_AWS_20:Port 8080 is plain HTTP for the api's calls only. People come through CloudFront, which redirects them.
  name               = var.name_prefix
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = local.subnet_ids

  # Refuses every request that two HTTP parsers could read differently, also some harmless unusual ones.
  desync_mitigation_mode     = "strictest"
  drop_invalid_header_fields = true
  preserve_host_header       = true
  idle_timeout               = 60 # below Tomcat's 75 s, so the app never closes a connection the balancer still uses
  enable_deletion_protection = true

  access_logs {
    bucket  = aws_s3_bucket.logs["alb"].id
    enabled = true
  }

  depends_on = [aws_s3_bucket_policy.logs]
}

resource "aws_lb_target_group" "api" {
  #checkov:skip=CKV_AWS_378:The certificate ends at the load balancer; this hop stays inside the private subnets.
  name                 = "${var.name_prefix}-api"
  vpc_id               = local.platform.vpc_id
  target_type          = "ip"
  protocol             = "HTTP"
  port                 = 8000
  deregistration_delay = 30

  # /readyz, not /healthz: an instance gets people only when its first slow calls are done. A new one needs one good answer;
  # after three bad ones in a row, which its start usually takes, two.
  health_check {
    path                = "/readyz"
    matcher             = "200"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group" "detector" {
  #checkov:skip=CKV_AWS_378:As from the api to the load balancer: plain HTTP inside the private subnets.
  name                 = "${var.name_prefix}-detector"
  vpc_id               = local.platform.vpc_id
  target_type          = "ip"
  protocol             = "HTTP"
  port                 = 8080
  deregistration_delay = 15 # longer than the longest call: the api gives up after 11 s

  # Mails have 15 to 800 KB and a detector has four processes, so the one with the fewest open calls gets the next.
  load_balancing_algorithm_type = "least_outstanding_requests"

  health_check {
    path                = "/healthz"
    matcher             = "200"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

# For people. There is no port 80, not even for a redirect, because CloudFront does that.
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.main.arn
  protocol          = "HTTPS"
  port              = 443
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  certificate_arn   = aws_acm_certificate_validation.alb.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }
}

# For the api's calls only (security_groups.tf). Without TLS: the way stays inside the private subnets, and the certificate
# above doesn't carry the balancer's own name, by which the api calls it.
resource "aws_lb_listener" "detector" {
  #checkov:skip=CKV_AWS_2:Only the api calls this port, inside the private subnets (docs/aws_target.md).
  #checkov:skip=CKV_AWS_103:No TLS on this port, so no TLS version either.
  load_balancer_arn = aws_lb.main.arn
  protocol          = "HTTP"
  port              = 8080

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.detector.arn
  }
}
