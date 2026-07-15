module "maps_cert" {
  source                    = "../../modules/acm-cert"
  domain_name               = "group5-procal.devopsinstitute.id"
  subject_alternative_names = ["group5-procal-api.devopsinstitute.id"]
  zone_id                   = data.terraform_remote_state.shared.outputs.public_zone_id
  tags                      = var.tags
}

resource "aws_lb" "pub" {
  name               = "${local.name_prefix}-maps-alb"
  internal           = false
  load_balancer_type = "application"
  subnets            = data.terraform_remote_state.shared.outputs.prod_public_subnet_ids
  security_groups    = [data.terraform_remote_state.shared.outputs.sg_prod_pubalb_id]
}

resource "aws_lb_listener" "pub_https" {
  load_balancer_arn = aws_lb.pub.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = module.maps_cert.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = module.maps_asg.target_group_arn
  }
}

resource "aws_lb_listener_rule" "block_metrics" {
  listener_arn = aws_lb_listener.pub_https.arn
  priority     = 1

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }

  condition {
    path_pattern {
      values = ["/metrics"]
    }
  }
}

resource "aws_lb_listener_rule" "dora" {
  listener_arn = aws_lb_listener.pub_https.arn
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

resource "aws_lb_listener" "pub_http" {
  load_balancer_arn = aws_lb.pub.arn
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

resource "aws_route53_record" "web" {
  zone_id = data.terraform_remote_state.shared.outputs.public_zone_id
  name    = "group5-procal.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.pub.dns_name
    zone_id                = aws_lb.pub.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "api" {
  zone_id = data.terraform_remote_state.shared.outputs.public_zone_id
  name    = "group5-procal-api.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.pub.dns_name
    zone_id                = aws_lb.pub.zone_id
    evaluate_target_health = true
  }
}

module "intalb_cert" {
  source      = "../../modules/acm-cert"
  domain_name = "group5-procal-intalb.devopsinstitute.id"
  zone_id     = data.terraform_remote_state.shared.outputs.public_zone_id
  tags        = var.tags
}

resource "aws_route53_zone" "intalb" {
  name = "group5-procal-intalb.devopsinstitute.id"
  vpc {
    vpc_id = data.terraform_remote_state.shared.outputs.vpc_id
  }
}

resource "aws_lb" "int" {
  name               = "${local.name_prefix}-int-alb"
  internal           = true
  load_balancer_type = "application"
  subnets            = data.terraform_remote_state.shared.outputs.prod_private_subnet_ids
  security_groups    = [data.terraform_remote_state.shared.outputs.sg_prod_internal_alb_id]
}

resource "aws_lb_target_group" "dora" {
  name        = "${local.name_prefix}-dora-int-tg"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id
  target_type = "instance"

  health_check {
    path                = "/health"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_autoscaling_attachment" "dora" {
  autoscaling_group_name = module.dora_asg.asg_name
  lb_target_group_arn    = aws_lb_target_group.dora.arn
}

resource "aws_lb_listener" "int_https" {
  load_balancer_arn = aws_lb.int.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = module.intalb_cert.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.dora.arn
  }
}

resource "aws_route53_record" "int" {
  zone_id = aws_route53_zone.intalb.zone_id
  name    = "group5-procal-intalb.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.int.dns_name
    zone_id                = aws_lb.int.zone_id
    evaluate_target_health = true
  }
}