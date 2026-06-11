# envs/prod — composition for the prod environment.
#
# Reads shared's network/sg/zone outputs via remote state, then stands up:
#   - service-asg for maps / dora / backpack-api / tico (maps/dora min 2, both AZs)
#   - RDS (Multi-AZ in prod)
#   - public ALB  (HTTPS -> maps, HTTP -> redirect)
#   - internal ALB (default -> dora, /reports/* -> backpack, /documents/* -> tico)

data "terraform_remote_state" "shared" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "procal/shared/terraform.tfstate"
    region = "ap-southeast-3"
  }
}

locals {
  s    = data.terraform_remote_state.shared.outputs
  env  = var.env
  tags = { Project = "procal", Environment = var.env, ManagedBy = "terraform" }

  # dev folds onto a single app subnet; prod spans both.
  app_subnets = slice(local.s.private_app_subnet_ids, 0, var.app_subnet_count)
}

# ---------------------------------------------------------------------------
# HTTP service ASGs.
# ---------------------------------------------------------------------------
module "maps" {
  source              = "../../modules/service-asg"
  env                 = local.env
  service             = "maps"
  vpc_id              = local.s.vpc_id
  vpc_zone_identifier = local.app_subnets
  security_group_ids  = [local.s.sg_maps_id]
  instance_type       = var.services["maps"].instance_type
  min_size            = var.services["maps"].min_size
  max_size            = var.services["maps"].max_size
  container_port      = 5173
  health_check_path   = "/health"
  tags                = local.tags
}

module "dora" {
  source              = "../../modules/service-asg"
  env                 = local.env
  service             = "dora"
  vpc_id              = local.s.vpc_id
  vpc_zone_identifier = local.app_subnets
  security_group_ids  = [local.s.sg_dora_id]
  instance_type       = var.services["dora"].instance_type
  min_size            = var.services["dora"].min_size
  max_size            = var.services["dora"].max_size
  container_port      = 8000
  health_check_path   = "/health"
  tags                = local.tags
}

module "backpack_api" {
  source              = "../../modules/service-asg"
  env                 = local.env
  service             = "backpack-api"
  vpc_id              = local.s.vpc_id
  vpc_zone_identifier = local.app_subnets
  security_group_ids  = [local.s.sg_backpack_api_id]
  instance_type       = var.services["backpack-api"].instance_type
  min_size            = var.services["backpack-api"].min_size
  max_size            = var.services["backpack-api"].max_size
  container_port      = 8000
  health_check_path   = "/health"
  tags                = local.tags
}

module "tico" {
  source              = "../../modules/service-asg"
  env                 = local.env
  service             = "tico"
  vpc_id              = local.s.vpc_id
  vpc_zone_identifier = local.app_subnets
  security_group_ids  = [local.s.sg_tico_id]
  instance_type       = var.services["tico"].instance_type
  min_size            = var.services["tico"].min_size
  max_size            = var.services["tico"].max_size
  container_port      = 8000
  health_check_path   = "/health"
  tags                = local.tags
}

# ---------------------------------------------------------------------------
# RDS.
# ---------------------------------------------------------------------------
module "data" {
  source             = "../../modules/data"
  env                = local.env
  subnet_ids         = local.s.private_data_subnet_ids
  security_group_ids = [local.s.sg_rds_id]
  instance_class     = var.rds_instance_class
  multi_az           = var.rds_multi_az
  allocated_storage  = var.rds_allocated_storage
  master_password    = var.rds_master_password
  tags               = local.tags
}

# ---------------------------------------------------------------------------
# Public ALB — internet-facing; HTTPS -> maps; HTTP -> redirect to 443.
# ---------------------------------------------------------------------------
resource "aws_lb" "public" {
  name               = "group5-procal-${local.env}-public-alb"
  load_balancer_type = "application"
  internal           = false
  subnets            = local.s.public_subnet_ids
  security_groups    = [local.s.sg_public_alb_id]
  tags               = merge(local.tags, { Name = "group5-procal-${local.env}-public-alb" })
}

resource "aws_lb_listener" "public_http" {
  load_balancer_arn = aws_lb.public.arn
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

resource "aws_lb_listener" "public_https" {
  load_balancer_arn = aws_lb.public.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = module.maps.target_group_arn
  }
}

# ---------------------------------------------------------------------------
# Dedicated public ALB for dora's direct API (diego iOS app) — its OWN
# internet-facing ALB, separate from the maps public ALB. HTTPS -> dora;
# HTTP -> redirect to 443. dora's existing target group belongs to the internal
# ALB and a target group can only attach to one load balancer, so a second TG
# (dora_public) fronts this ALB.
# NOTE: this exposes dora directly to the internet — its /auth/* endpoints are
# internet-facing. WAF rate-limiting on those is the recommended follow-up.
# ---------------------------------------------------------------------------
resource "aws_lb" "dora_api" {
  name               = "group5-procal-${local.env}-dora-alb"
  load_balancer_type = "application"
  internal           = false
  subnets            = local.s.public_subnet_ids
  security_groups    = [local.s.sg_dora_alb_id]
  tags               = merge(local.tags, { Name = "group5-procal-${local.env}-dora-alb" })
}

resource "aws_lb_target_group" "dora_public" {
  name        = "group5-procal-${local.env}-dora-public"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = local.s.vpc_id
  target_type = "instance"

  health_check {
    path                = "/health"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  deregistration_delay = 30

  tags = merge(local.tags, { Name = "group5-procal-${local.env}-dora-public" })
}

# Attach the dora ASG (managed inside the service-asg module) to the public TG.
resource "aws_autoscaling_traffic_source_attachment" "dora_public" {
  autoscaling_group_name = module.dora.asg_name

  traffic_source {
    identifier = aws_lb_target_group.dora_public.arn
    type       = "elbv2"
  }
}

resource "aws_lb_listener" "dora_api_http" {
  load_balancer_arn = aws_lb.dora_api.arn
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

resource "aws_lb_listener" "dora_api_https" {
  load_balancer_arn = aws_lb.dora_api.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.api_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.dora_public.arn
  }
}

# ---------------------------------------------------------------------------
# Internal ALB — private; path-based: default -> dora, /reports/* -> backpack,
# /documents/* -> tico.
# ---------------------------------------------------------------------------
resource "aws_lb" "internal" {
  name               = "group5-procal-${local.env}-internal-alb"
  load_balancer_type = "application"
  internal           = true
  subnets            = local.app_subnets
  security_groups    = [local.s.sg_internal_alb_id]
  tags               = merge(local.tags, { Name = "group5-procal-${local.env}-internal-alb" })
}

resource "aws_lb_listener" "internal" {
  load_balancer_arn = aws_lb.internal.arn
  port              = 8000
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = module.dora.target_group_arn
  }
}

resource "aws_lb_listener_rule" "reports_to_backpack" {
  listener_arn = aws_lb_listener.internal.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = module.backpack_api.target_group_arn
  }

  condition {
    path_pattern {
      values = ["/reports/*"]
    }
  }
}

resource "aws_lb_listener_rule" "documents_to_tico" {
  listener_arn = aws_lb_listener.internal.arn
  priority     = 20

  action {
    type             = "forward"
    target_group_arn = module.tico.target_group_arn
  }

  condition {
    path_pattern {
      values = ["/documents/*"]
    }
  }
}

# ---------------------------------------------------------------------------
# DNS — public A/ALIAS -> public ALB; private ALIAS records -> internal ALB.
# ---------------------------------------------------------------------------
resource "aws_route53_record" "public_app" {
  zone_id = local.s.public_zone_id
  name    = local.s.public_zone_name
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = true
  }
}

# Public ALIAS for the direct dora API hostname (diego iOS app) -> dedicated dora ALB.
resource "aws_route53_record" "public_api" {
  zone_id = local.s.public_zone_id
  name    = var.api_hostname
  type    = "A"

  alias {
    name                   = aws_lb.dora_api.dns_name
    zone_id                = aws_lb.dora_api.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "internal" {
  for_each = toset(["dora", "backpack", "tico", "grafana", "sonarqube"])

  zone_id = local.s.private_zone_id
  name    = "${each.value}.${local.s.private_zone_name}"
  type    = "A"

  alias {
    name                   = aws_lb.internal.dns_name
    zone_id                = aws_lb.internal.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "db_internal" {
  zone_id = local.s.private_zone_id
  name    = "db.${local.s.private_zone_name}"
  type    = "CNAME"
  ttl     = 300
  records = [module.data.db_address]
}
