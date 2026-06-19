resource "aws_acm_certificate" "intalb" {
  domain_name       = "group5-procal-intalb.devopsinstitute.id"
  validation_method = "DNS"
  tags              = merge(var.tags, { Name = "${local.name_prefix}-intalb-cert" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "intalb_cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.intalb.domain_validation_options : dvo.domain_name => {
      name    = dvo.resource_record_name
      type    = dvo.resource_record_type
      records = [dvo.resource_record_value]
    }
  }

  zone_id         = local.s.public_zone_id
  name            = each.value.name
  type            = each.value.type
  records         = each.value.records
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "intalb" {
  certificate_arn         = aws_acm_certificate.intalb.arn
  validation_record_fqdns = [for record in aws_route53_record.intalb_cert_validation : record.fqdn]
}

resource "aws_route53_zone" "intalb_private" {
  name = "group5-procal-intalb.devopsinstitute.id"
  vpc {
    vpc_id = local.s.vpc_id
  }
}

resource "aws_lb" "maps_alb" {
  internal           = false
  load_balancer_type = "application"
  subnets            = local.s.prod_public_subnet_ids
  security_groups    = [local.s.sg_prod_pubalb_id]
  name               = "${local.name_prefix}-maps-alb"
}

resource "aws_lb_listener" "maps_alb_https_listener" {
  load_balancer_arn = aws_lb.maps_alb.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = local.s.maps_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = module.maps_asg.target_group_arn
  }
}

resource "aws_lb_listener_rule" "maps_alb_https_listener_rule" {
  listener_arn = aws_lb_listener.maps_alb_https_listener.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = module.dora_asg.target_group_arn
  }

  condition {
    host_header {
      values = ["group5-procal-api.devopsinstitute.id"]
    }
  }
}

resource "aws_lb_listener" "maps_alb_http_listener" {
  load_balancer_arn = aws_lb.maps_alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_route53_record" "maps_alb" {
  zone_id = local.s.public_zone_id
  name    = "group5-procal.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.maps_alb.dns_name
    zone_id                = aws_lb.maps_alb.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "api" {
  zone_id = local.s.public_zone_id
  name    = "group5-procal-api.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.maps_alb.dns_name
    zone_id                = aws_lb.maps_alb.zone_id
    evaluate_target_health = true
  }
}