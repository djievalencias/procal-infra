# Fetch Atlassian's published IP ranges at plan time and keep only the IPv4
# EGRESS CIDRs (where Bitbucket connects FROM to deliver webhooks). The ALB SG
# is restricted to these — self-updating, so no manual list to maintain.
# If var.atlantis_bitbucket_ip_cidrs is set (non-empty) it OVERRIDES the feed
# (escape hatch if the feed is unreachable or you want to pin the list).
data "http" "atlassian_ip_ranges" {
  url = "https://ip-ranges.atlassian.com/"
}

locals {
  _atlassian_egress_cidrs = [
    for item in jsondecode(data.http.atlassian_ip_ranges.response_body).items :
    item.cidr
    if contains(item.direction, "egress") && can(cidrhost(item.cidr, 0)) && !strcontains(item.cidr, ":")
  ]
  atlantis_alb_cidrs = length(var.atlantis_bitbucket_ip_cidrs) > 0 ? var.atlantis_bitbucket_ip_cidrs : local._atlassian_egress_cidrs
}

module "atlantis_cert" {
  source      = "../modules/acm-cert"
  domain_name = var.atlantis_hostname
  zone_id     = data.aws_route53_zone.public.zone_id
}

resource "aws_lb" "atlantis" {
  name               = "${var.name_prefix}-atlantis-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [module.network.sg_atlantis_alb_id]
  subnets            = module.network.prod_public_subnet_ids

  tags = { Name = "${var.name_prefix}-atlantis-alb" }
}

resource "aws_lb_target_group" "atlantis" {
  name        = "${var.name_prefix}-atlantis-tg"
  port        = 4141
  protocol    = "HTTP"
  vpc_id      = module.network.vpc_id
  target_type = "instance"

  health_check {
    path                = "/healthz"
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  tags = { Name = "${var.name_prefix}-atlantis-tg" }
}

# Register the Atlantis instance in the target group.
resource "aws_lb_target_group_attachment" "atlantis" {
  target_group_arn = aws_lb_target_group.atlantis.arn
  target_id        = module.atlantis_ec2.instance_id
  port             = 4141
}

resource "aws_lb_listener" "atlantis_https" {
  load_balancer_arn = aws_lb.atlantis.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = module.atlantis_cert.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.atlantis.arn
  }
}

# DNS: the public hostname Bitbucket resolves -> the ALB.
resource "aws_route53_record" "atlantis" {
  zone_id = data.aws_route53_zone.public.zone_id
  name    = var.atlantis_hostname
  type    = "A"

  alias {
    name                   = aws_lb.atlantis.dns_name
    zone_id                = aws_lb.atlantis.zone_id
    evaluate_target_health = true
  }
}
