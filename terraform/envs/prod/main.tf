# envs/prod — composition for the prod environment.
#
# Reads shared's network / SG / zone outputs via remote state (local.s.X), then
# stands up:
#   - service-asg for maps / dora (min 1, max 2)
#   - RDS (Single-AZ per Confluence)
#   - shared public ALB (default -> maps; host rule group5-procal-api.* -> dora)
#   - internal ALB (private; maps -> dora on :8000 via dora.procal.devopsinstitute.id)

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
}

# ---------------------------------------------------------------------------
# ACM certificate for the maps public ALB HTTPS listener (DNS-validated, ISSUED
# in the public zone). The dora API cert is passed in via var.api_certificate_arn
# (no cert exists yet for group5-procal-api.devopsinstitute.id).
# ---------------------------------------------------------------------------
data "aws_acm_certificate" "maps" {
  domain   = "group5-procal.devopsinstitute.id"
  statuses = ["ISSUED"]
}

# ---------------------------------------------------------------------------
# Per-env customer-managed IAM policies. AWS-managed attaches are denied on the
# Learners account, so the instance roles get scoped customer-managed policies:
#   - secret-manager: read the prod RDS secret.
#   - sqs: send/receive on the boots notifications queue.
# ---------------------------------------------------------------------------
resource "aws_iam_policy" "secret_manager" {
  name        = "group5-procal-${local.env}-secret-manager-policy"
  description = "Read the prod RDS Secrets Manager secret."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "arn:aws:secretsmanager:*:*:secret:group5-procal-${local.env}-rds-sm*"
      }
    ]
  })

  tags = merge(local.tags, { Name = "group5-procal-${local.env}-secret-manager-policy" })
}

resource "aws_iam_policy" "sqs" {
  name        = "group5-procal-${local.env}-sqs-policy"
  description = "Send/receive on the boots notifications SQS queue."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes",
        ]
        # The boots queue is the SHARED event backbone (messaging module runs with
        # env="shared"), so it is group5-procal-shared-boots-notifications — not per-env.
        Resource = "arn:aws:sqs:*:*:group5-procal-shared-boots-notifications*"
      }
    ]
  })

  tags = merge(local.tags, { Name = "group5-procal-${local.env}-sqs-policy" })
}

# ---------------------------------------------------------------------------
# Per-service instance IAM roles (maps, dora). Each carries the mandatory
# permissions boundary (set inside the module) and the four customer-managed
# policies below.
# ---------------------------------------------------------------------------
module "instance_iam" {
  source   = "../../modules/instance-iam"
  for_each = toset(["maps", "dora"])

  env     = local.env
  service = each.key
  policy_arns = [
    local.s.ssm_access_policy_arn,
    local.s.artifacts_policy_arn,
    aws_iam_policy.secret_manager.arn,
    aws_iam_policy.sqs.arn,
  ]
  tags = local.tags
}

# ---------------------------------------------------------------------------
# HTTP service ASGs (min 1 / max 2, prod private subnets).
# ---------------------------------------------------------------------------
module "maps" {
  source                = "../../modules/service-asg"
  env                   = local.env
  service               = "maps"
  vpc_id                = local.s.vpc_id
  vpc_zone_identifier   = local.s.prod_private_subnet_ids
  security_group_ids    = [local.s.sg_prod_maps_id]
  instance_type         = var.services["maps"].instance_type
  min_size              = var.services["maps"].min_size
  max_size              = var.services["maps"].max_size
  container_port        = 5173
  health_check_path     = "/health"
  instance_profile_name = module.instance_iam["maps"].instance_profile_name
  key_name              = "Group2-aform-dedrick-keypair"
  tags                  = local.tags
}

module "dora" {
  source                = "../../modules/service-asg"
  env                   = local.env
  service               = "dora"
  vpc_id                = local.s.vpc_id
  vpc_zone_identifier   = local.s.prod_private_subnet_ids
  security_group_ids    = [local.s.sg_prod_dora_id]
  instance_type         = var.services["dora"].instance_type
  min_size              = var.services["dora"].min_size
  max_size              = var.services["dora"].max_size
  container_port        = 8000
  health_check_path     = "/health"
  instance_profile_name = module.instance_iam["dora"].instance_profile_name
  key_name              = "Group2-aform-dedrick-keypair"
  tags                  = local.tags
}

# ---------------------------------------------------------------------------
# RDS (Single-AZ per Confluence).
# ---------------------------------------------------------------------------
module "data" {
  source             = "../../modules/data"
  env                = local.env
  subnet_ids         = local.s.prod_private_subnet_ids
  security_group_ids = [local.s.sg_prod_rds_id]
  instance_class     = var.rds_instance_class
  multi_az           = false
  allocated_storage  = var.rds_allocated_storage
  tags               = local.tags
}

# ---------------------------------------------------------------------------
# Shared public ALB — internet-facing. Default action -> maps (browser hits
# group5-procal.devopsinstitute.id); a host-header rule routes the diego API
# hostname (group5-procal-api.devopsinstitute.id) -> dora. HTTP -> 443 redirect.
# ---------------------------------------------------------------------------
resource "aws_lb" "public" {
  name               = "group5-procal-${local.env}-public-alb"
  load_balancer_type = "application"
  internal           = false
  subnets            = local.s.prod_public_subnet_ids
  security_groups    = [local.s.sg_prod_pubalb_id]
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
  certificate_arn   = data.aws_acm_certificate.maps.arn

  # Default: browser traffic -> maps.
  default_action {
    type             = "forward"
    target_group_arn = module.maps.target_group_arn
  }
}

# Second cert (SNI) for the dora API hostname — attached only when provided.
# diego hits group5-procal-api.devopsinstitute.id, so that cert must cover it;
# until var.api_certificate_arn is set the TLS handshake for that host serves
# the default (maps) cert.
resource "aws_lb_listener_certificate" "dora_api" {
  count           = var.api_certificate_arn == "" ? 0 : 1
  listener_arn    = aws_lb_listener.public_https.arn
  certificate_arn = var.api_certificate_arn
}

# dora target group on the shared ALB (the diego API path). The dora ASG also
# registers here (separate from the module TG the internal ALB uses).
resource "aws_lb_target_group" "dora" {
  name        = "group5-procal-${local.env}-dora-tg"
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

  tags = merge(local.tags, { Name = "group5-procal-${local.env}-dora-tg" })
}

resource "aws_autoscaling_traffic_source_attachment" "dora_public" {
  autoscaling_group_name = module.dora.asg_name

  traffic_source {
    identifier = aws_lb_target_group.dora.arn
    type       = "elbv2"
  }
}

# Host rule: diego API hostname -> dora. NOTE: dora is reachable from the
# internet via this rule — WAF rate-limiting on /auth/* is the recommended
# follow-up.
resource "aws_lb_listener_rule" "api_to_dora" {
  listener_arn = aws_lb_listener.public_https.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.dora.arn
  }

  condition {
    host_header {
      values = ["group5-procal-api.devopsinstitute.id"]
    }
  }
}

# ---------------------------------------------------------------------------
# Internal ALB — private; maps -> dora east-west on :8000 so maps never uses
# dora's public endpoint. Reuses the dora ASG's module target group (the ASG is
# already registered into it).
# ---------------------------------------------------------------------------
resource "aws_lb" "internal" {
  name               = "group5-procal-${local.env}-internal-alb"
  load_balancer_type = "application"
  internal           = true
  subnets            = local.s.prod_private_subnet_ids
  security_groups    = [local.s.sg_prod_internal_alb_id]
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

# ---------------------------------------------------------------------------
# DNS — public ALIAS records in devopsinstitute.id; private dora -> internal ALB.
# ---------------------------------------------------------------------------
resource "aws_route53_record" "maps" {
  zone_id = local.s.public_zone_id
  name    = "group5-procal.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "dora" {
  zone_id = local.s.public_zone_id
  name    = "group5-procal-api.devopsinstitute.id"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = true
  }
}

# Private: maps -> dora via the internal ALB (apex of the dora.procal private zone).
resource "aws_route53_record" "dora_internal" {
  zone_id = local.s.dora_private_zone_id
  name    = local.s.dora_private_zone_name
  type    = "A"

  alias {
    name                   = aws_lb.internal.dns_name
    zone_id                = aws_lb.internal.zone_id
    evaluate_target_health = true
  }
}
