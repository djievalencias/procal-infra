# modules/service-asg — prod service tier: launch template + ASG + target group
# + CPU target-tracking scaling. The target group is created here and its ARN is
# OUTPUT so edge.tf can attach it to the ALB listener (the ASG auto-registers its
# instances into the TG; the ALB routes to the TG).

locals {
  name = "${var.name_prefix}-${var.service}"

  # AMI selection (prod app tier):
  #   1. explicit app_ami_id override (CI can pin an exact bake), else
  #   2. the self-owned group5-procal-app baked AMI when use_baked_ami = true, else
  #   3. the stock Ubuntu Jammy AMI (default — lets configs plan before the first bake).
  image_id = coalesce(
    var.app_ami_id,
    var.use_baked_ami ? one(data.aws_ami.app[*].id) : data.aws_ami.ubuntu.id,
  )
}

# Stock Ubuntu Jammy — the pre-bake fallback (also what staging instances use).
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Self-owned Packer bake — selected only when use_baked_ami = true (and no explicit
# app_ami_id). Matches the AMI Packer produces: Name=group5-procal-app, tag role=app.
data "aws_ami" "app" {
  count       = var.use_baked_ami && var.app_ami_id == null ? 1 : 0
  most_recent = true
  owners      = ["self"]
  filter {
    name   = "tag:role"
    values = ["app"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ── Launch template: the instance blueprint the ASG stamps out. ───────────────
resource "aws_launch_template" "this" {
  name_prefix   = "${local.name}-lt-"
  image_id      = local.image_id
  instance_type = var.instance_type
  key_name      = var.key_name
  user_data     = var.user_data == null ? null : base64encode(var.user_data)

  iam_instance_profile {
    name = var.instance_profile_name
  }

  vpc_security_group_ids = var.security_group_ids

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size = var.root_volume_size
      volume_type = "gp3"
      encrypted   = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags          = merge({ Name = "${local.name}-ec2" }, var.tags)
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ── Target group: the ALB routes here; the ASG registers instances into it. ───
resource "aws_lb_target_group" "this" {
  name        = "${local.name}-tg"
  port        = var.app_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    path                = var.health_check_path
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  tags = { Name = "${local.name}-tg" }
}

# ── Autoscaling group across the private subnets. ─────────────────────────────
resource "aws_autoscaling_group" "this" {
  name                = "${local.name}-asg"
  min_size            = var.min_size
  max_size            = var.max_size
  desired_capacity    = var.desired_capacity
  vpc_zone_identifier = var.subnet_ids
  target_group_arns   = [aws_lb_target_group.this.arn]

  # EC2 (not ELB) on purpose: an appless instance (pointer=none on day one, or
  # a pre-first-promotion apply) must idle, not enter an ELB kill-replace churn
  # loop. Revisit ELB self-healing once BOTH hold: (1) the first prod promotion
  # has proven the pointer flow end-to-end, (2) alloy observability is real so
  # a dark fleet alerts instead of silently 503ing.
  health_check_type         = "EC2"
  health_check_grace_period = 300

  launch_template {
    id = aws_launch_template.this.id
    # Pin the numeric latest version (NOT the literal "$Latest"): a re-bake+apply
    # mints a new LT version, so this attribute changes, Terraform sees an ASG
    # diff, and the instance_refresh below actually fires. With "$Latest" the ASG
    # attribute never changes on a new LT version, so the refresh stays inert and
    # a re-bake silently rolls nothing.
    version = aws_launch_template.this.latest_version
  }

  # Roll the fleet automatically when the launch template changes (i.e. a
  # deliberate post-bake apply picked up a new AMI) — without this, a re-bake
  # silently changes nothing until instances happen to churn. App-only deploys
  # never touch the launch template, so this never fires for them. Each
  # replacement instance boot self-deploys the current pointer.
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
  }

  tag {
    key                 = "Name"
    value               = "${local.name}-asg"
    propagate_at_launch = false
  }

  # App tags (project/service/env) propagate onto launched instances so the
  # Ansible dynamic inventory + SSM tag-targeting find them.
  dynamic "tag" {
    for_each = var.tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true

    # An ASG can belong to more target groups than this module knows about:
    # prod's dora ASG is also attached to the internal ALB's target group via a
    # standalone aws_autoscaling_attachment in envs/prod/edge.tf. Mixing an
    # inline target_group_arns with aws_autoscaling_attachment is a documented
    # conflict — without this, every plan wants to strip the externally-attached
    # target group (i.e. detach dora from the internal ALB). Ignore it so the
    # attachment stays authoritative for the extras.
    ignore_changes = [target_group_arns]
  }
}

# ── CPU target-tracking scaling policy. ───────────────────────────────────────
resource "aws_autoscaling_policy" "cpu" {
  name                   = "${local.name}-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.cpu_target
  }
}
