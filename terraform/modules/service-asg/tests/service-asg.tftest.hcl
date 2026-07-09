mock_provider "aws" {
  mock_data "aws_ami" {
    defaults = {
      id           = "ami-0123456789abcdef0"
      architecture = "x86_64"
    }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-3:092201262369:targetgroup/group5-procal-prod-maps-tg/0123456789abcdef" }
  }
}

variables {
  name_prefix           = "group5-procal-prod"
  service               = "maps"
  vpc_id                = "vpc-00000000000000000"
  subnet_ids            = ["subnet-aaaa", "subnet-bbbb"]
  security_group_ids    = ["sg-00000000000000000"]
  instance_profile_name = "group5-procal-prod-maps-instance-profile"
  instance_type         = "t3.small"
  root_volume_size      = 20
  app_port              = 3000
}

run "names_follow_convention" {
  command = plan

  assert {
    condition     = aws_launch_template.this.name_prefix == "group5-procal-prod-maps-lt-"
    error_message = "launch template name_prefix should be <name_prefix>-<service>-lt-."
  }
  assert {
    condition     = aws_lb_target_group.this.name == "group5-procal-prod-maps-tg"
    error_message = "target group name should be <name_prefix>-<service>-tg."
  }
  assert {
    condition     = aws_autoscaling_group.this.name == "group5-procal-prod-maps-asg"
    error_message = "ASG name should be <name_prefix>-<service>-asg."
  }
  assert {
    condition     = aws_autoscaling_policy.cpu.name == "group5-procal-prod-maps-cpu-target"
    error_message = "scaling policy name should be <name_prefix>-<service>-cpu-target."
  }
}

run "launch_template_is_hardened" {
  command = plan

  assert {
    condition     = one(aws_launch_template.this.metadata_options).http_tokens == "required"
    error_message = "IMDSv2 must be enforced (http_tokens = required)."
  }
  assert {
    condition     = one(one(aws_launch_template.this.block_device_mappings).ebs).encrypted == "true"
    error_message = "root volume must be encrypted."
  }
  assert {
    condition     = one(one(aws_launch_template.this.block_device_mappings).ebs).volume_type == "gp3"
    error_message = "root volume must be gp3."
  }
}

run "target_group_health_check" {
  command = plan

  assert {
    condition     = aws_lb_target_group.this.port == 3000
    error_message = "target group port must match app_port."
  }
  assert {
    condition     = aws_lb_target_group.this.protocol == "HTTP"
    error_message = "target group protocol must be HTTP."
  }
  assert {
    condition     = one(aws_lb_target_group.this.health_check).path == "/health"
    error_message = "health check path should default to /health."
  }
  assert {
    condition     = one(aws_lb_target_group.this.health_check).matcher == "200"
    error_message = "health check must expect HTTP 200."
  }
}

run "asg_is_ha_and_sized" {
  command = plan

  assert {
    condition     = aws_autoscaling_group.this.vpc_zone_identifier == toset(["subnet-aaaa", "subnet-bbbb"])
    error_message = "ASG must span both private subnets for HA."
  }
  assert {
    condition = (
      aws_autoscaling_group.this.min_size == 1 &&
      aws_autoscaling_group.this.desired_capacity == 1 &&
      aws_autoscaling_group.this.max_size == 2
    )
    error_message = "default sizing should be min=1, desired=1, max=2."
  }
  assert {
    condition     = one(aws_autoscaling_group.this.instance_refresh).strategy == "Rolling"
    error_message = "ASG must roll instances (instance_refresh Rolling) when its launch template version changes."
  }
}

run "asg_sizing_override" {
  command = plan

  variables {
    min_size         = 2
    desired_capacity = 2
    max_size         = 4
  }

  assert {
    condition = (
      aws_autoscaling_group.this.min_size == 2 &&
      aws_autoscaling_group.this.desired_capacity == 2 &&
      aws_autoscaling_group.this.max_size == 4
    )
    error_message = "min/desired/max must honor the input variables."
  }
}

run "cpu_target_tracking" {
  command = plan

  assert {
    condition     = one(aws_autoscaling_policy.cpu.target_tracking_configuration).target_value == 60
    error_message = "CPU scaling target should default to 60%."
  }
  assert {
    condition     = one(one(aws_autoscaling_policy.cpu.target_tracking_configuration).predefined_metric_specification).predefined_metric_type == "ASGAverageCPUUtilization"
    error_message = "scaling must track average ASG CPU utilization."
  }
}

run "asg_registers_into_target_group" {
  command = apply

  assert {
    condition     = contains(aws_autoscaling_group.this.target_group_arns, aws_lb_target_group.this.arn)
    error_message = "ASG must register instances into its target group."
  }
}

# Default (use_baked_ami = false): launch template uses the stock Ubuntu AMI.
run "defaults_to_stock_ubuntu_ami" {
  command = apply

  assert {
    condition     = aws_launch_template.this.image_id == data.aws_ami.ubuntu.id
    error_message = "with use_baked_ami=false the launch template must use the stock Ubuntu AMI."
  }
}

# Explicit app_ami_id override wins regardless of use_baked_ami.
run "app_ami_id_override_wins" {
  command = apply

  variables {
    use_baked_ami = true
    app_ami_id    = "ami-00000000000000abc"
  }

  assert {
    condition     = aws_launch_template.this.image_id == "ami-00000000000000abc"
    error_message = "an explicit app_ami_id must override AMI discovery."
  }
}

# App tags propagate to launched instances (LT tag_specifications + ASG tag).
run "app_tags_propagate_to_instances" {
  command = apply

  variables {
    tags = { project = "procal", service = "maps", env = "prod" }
  }

  assert {
    condition     = one([for ts in aws_launch_template.this.tag_specifications : ts if ts.resource_type == "instance"]).tags["project"] == "procal"
    error_message = "launch template instance tag_specifications must carry the project tag."
  }
  assert {
    condition     = contains([for t in aws_autoscaling_group.this.tag : t.key if t.propagate_at_launch], "service")
    error_message = "the ASG must propagate the service tag to launched instances."
  }
}
