mock_provider "aws" {}

variables {
  name_prefix                 = "group5-procal-staging"
  service                     = "maps"
  instance_type               = "t3.small"
  root_volume_size            = 20
  subnet_id                   = "subnet-1234567890abcdef0"
  security_group_ids          = ["sg-1234567890abcdef0"]
  instance_profile_name       = "group5-procal-staging-maps-instance-profile"
  associate_public_ip_address = false
}

# The computed name follows the convention <name_prefix>-<service>-ec2.
run "name_convention" {
  command = plan

  assert {
    condition     = aws_instance.this.tags["Name"] == "group5-procal-staging-maps-ec2"
    error_message = "instance Name tag should be <name_prefix>-<service>-ec2."
  }
}

# Security invariant: IMDSv2 enforced (http_tokens = required).
run "imdsv2_enforced" {
  command = plan

  assert {
    condition     = one(aws_instance.this.metadata_options).http_tokens == "required"
    error_message = "IMDSv2 must be enforced (http_tokens = required) to block SSRF credential theft."
  }
}

# Security invariant: encrypted root volume.
run "encrypted_root_volume" {
  command = plan

  assert {
    condition     = one(aws_instance.this.root_block_device).encrypted == true
    error_message = "root volume must be encrypted."
  }
}

# Private by default: no public IP.
run "no_public_ip_by_default" {
  command = plan

  assert {
    condition     = aws_instance.this.associate_public_ip_address == false
    error_message = "instances should not get a public IP (private subnets only)."
  }
}

# tags default to no-op (only the Name tag) so existing callers are unaffected.
run "tags_default_to_name_only" {
  command = plan

  assert {
    condition     = aws_instance.this.tags == tomap({ Name = "group5-procal-staging-maps-ec2" })
    error_message = "with no tags input the instance should carry only its Name tag."
  }
}

# App callers can set the lowercase inventory/SSM-targeting keys.
run "app_tags_are_merged" {
  command = plan

  variables {
    tags = { project = "procal", service = "maps", env = "staging" }
  }

  assert {
    condition = (
      aws_instance.this.tags["project"] == "procal" &&
      aws_instance.this.tags["service"] == "maps" &&
      aws_instance.this.tags["env"] == "staging" &&
      aws_instance.this.tags["Name"] == "group5-procal-staging-maps-ec2"
    )
    error_message = "app tags (project/service/env) must merge alongside the Name tag."
  }
}