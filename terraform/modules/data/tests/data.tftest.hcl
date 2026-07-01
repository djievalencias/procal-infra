mock_provider "aws" {}

variables {
  name_prefix        = "group5-procal-test"
  subnet_ids         = ["subnet-aaaa00000000aaaa0", "subnet-bbbb00000000bbbb0"]
  security_group_ids = ["sg-cccc00000000cccc0"]
  databases = {
    rds = {
      instance_class    = "db.t4g.micro"
      allocated_storage = 20
    }
  }
}

run "kms_free_defaults" {
  command = apply

  assert {
    condition     = aws_db_instance.this["rds"].manage_master_user_password != true
    error_message = "Default must NOT let RDS manage the master password (that needs KMS)."
  }
  assert {
    condition     = aws_db_instance.this["rds"].password == random_password.this["rds"].result
    error_message = "Self-managed password must come from random_password."
  }
  assert {
    condition     = contains(keys(output.master_usernames), "rds") && contains(keys(output.db_hosts), "rds") && contains(keys(output.db_ports), "rds")
    error_message = "Outputs master_usernames/db_hosts/db_ports must be keyed by database name."
  }
}

run "managed_password_mode" {
  command = apply

  variables {
    manage_master_user_password = true
  }

  assert {
    condition     = aws_db_instance.this["rds"].manage_master_user_password == true
    error_message = "manage_master_user_password=true must enable the RDS-managed secret."
  }
  assert {
    condition     = aws_db_instance.this["rds"].password == null
    error_message = "When RDS manages the password, the password argument must be null."
  }
}

run "unencrypted_by_default" {
  command = plan

  assert {
    condition     = aws_db_instance.this["rds"].storage_encrypted == false
    error_message = "storage must default to unencrypted (learner SSO lacks KMS; encryption is opt-in via tfvars)."
  }
}

run "encryption_can_be_enabled" {
  command = plan

  variables {
    storage_encrypted = true
  }

  assert {
    condition     = aws_db_instance.this["rds"].storage_encrypted == true
    error_message = "storage_encrypted=true must enable encryption (the learner-atlantis-role apply path)."
  }
}

run "defaults_are_cost_safe" {
  command = plan

  assert {
    condition     = aws_db_instance.this["rds"].multi_az == false
    error_message = "multi_az must default to false (single-AZ is the cost-safe default)."
  }
  assert {
    condition     = aws_db_instance.this["rds"].apply_immediately == true
    error_message = "apply_immediately must default to true (fine for staging iteration)."
  }
}

run "prod_safety_knobs" {
  command = plan

  variables {
    databases = {
      rds = {
        instance_class      = "db.t4g.small"
        allocated_storage   = 20
        multi_az            = true
        apply_immediately   = false
        deletion_protection = true
        skip_final_snapshot = false
      }
    }
  }

  assert {
    condition     = aws_db_instance.this["rds"].multi_az == true
    error_message = "prod must run Multi-AZ."
  }
  assert {
    condition     = aws_db_instance.this["rds"].apply_immediately == false
    error_message = "prod must NOT apply changes immediately (avoid disruptive mid-day applies)."
  }
  assert {
    condition     = aws_db_instance.this["rds"].deletion_protection == true
    error_message = "prod must have deletion protection on."
  }
  assert {
    condition     = aws_db_instance.this["rds"].skip_final_snapshot == false
    error_message = "prod must take a final snapshot on destroy."
  }
  assert {
    condition     = aws_db_instance.this["rds"].final_snapshot_identifier != null
    error_message = "a final snapshot identifier must be set when skip_final_snapshot is false."
  }
}

run "app_database_is_created" {
  command = plan

  variables {
    databases = {
      rds = {
        instance_class    = "db.t4g.micro"
        allocated_storage = 20
        db_name           = "dora"
      }
    }
  }

  assert {
    condition     = aws_db_instance.this["rds"].db_name == "dora"
    error_message = "db_name must flow through to the instance so the app database is created."
  }
}
