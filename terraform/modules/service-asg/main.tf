# modules/service-asg — reusable HTTP-service tier:
#   launch template (x86_64 AMI) + ASG + target group + TG attachment +
#   a target-tracking (CPU) scaling policy.
#
# The ALB + listener rules that route to this target group live in the env
# composition (envs/<env>), which passes the TG ARN into its listener rules.

locals {
  name = "group5-procal-${var.env}-${var.service}"
  tags = merge(var.tags, {
    Project     = "procal"
    Environment = var.env
    Service     = var.service
    ManagedBy   = "terraform"
  })

  # When ami_id is left empty, resolve the Packer-baked x86_64 image from SSM.
  resolved_ami_id = var.ami_id != "" ? var.ami_id : data.aws_ssm_parameter.ami[0].value
}

# AMI lookup: /group5-procal/<env>/ami/<service>  (x86_64). Only created when not pinned.
data "aws_ssm_parameter" "ami" {
  count = var.ami_id == "" ? 1 : 0
  name  = "/group5-procal/${var.env}/ami/${var.service}"
}

resource "aws_launch_template" "this" {
  name_prefix   = "${local.name}-"
  image_id      = local.resolved_ami_id
  instance_type = var.instance_type

  # Only set a key pair when one is provided (null -> attribute omitted).
  key_name = var.key_name

  dynamic "iam_instance_profile" {
    for_each = var.instance_profile_name == null ? [] : [var.instance_profile_name]
    content {
      name = iam_instance_profile.value
    }
  }

  network_interfaces {
    security_groups             = var.security_group_ids
    associate_public_ip_address = false
  }

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  tag_specifications {
    resource_type = "instance"
    tags = merge(local.tags, {
      Name    = local.name
      service = var.service # SSM send-command targets by this tag
      env     = var.env
    })
  }

  tags = local.tags
}

resource "aws_lb_target_group" "this" {
  name        = "${local.name}-tg"
  port        = var.container_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    path                = var.health_check_path
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  # Tuned for graceful rolling deploys (drain in-flight requests).
  deregistration_delay = 30

  tags = local.tags
}

resource "aws_autoscaling_group" "this" {
  name                = "${local.name}-asg"
  min_size            = var.min_size
  max_size            = var.max_size
  desired_capacity    = var.desired_capacity
  vpc_zone_identifier = var.vpc_zone_identifier
  target_group_arns   = [aws_lb_target_group.this.arn] # TG attachment to the ASG
  health_check_type   = "ELB"

  launch_template {
    id      = aws_launch_template.this.id
    version = "$Latest"
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
  }

  dynamic "tag" {
    for_each = local.tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Target-tracking scaling on average CPU.
resource "aws_autoscaling_policy" "cpu" {
  name                   = "${local.name}-cpu-tt"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.target_cpu_utilization
  }
}
