# Unit tests for modules/data — against a fully mocked AWS provider (no creds,
# no real resources). random_password (hashicorp/random) runs for real — it's
# pure compute. Run from modules/data:
#   terraform init -backend=false && terraform test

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

# Default path is KMS-free: storage unencrypted, RDS does NOT manage the
# password (the module generates one), and connection outputs are keyed by db.
run "kms_free_defaults" {
  command = apply

  assert {
    condition     = aws_db_instance.this["rds"].storage_encrypted == false
    error_message = "Default must be unencrypted storage (learner identity lacks KMS perms)."
  }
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

# Managed-password mode: the toggle enables the RDS-managed secret, and the
# module must leave password null (the two ConflictWith in the provider).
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

# Encryption is a static toggle.
run "encryption_on" {
  command = plan

  variables {
    storage_encrypted = true
  }

  assert {
    condition     = aws_db_instance.this["rds"].storage_encrypted == true
    error_message = "storage_encrypted=true must enable storage encryption."
  }
}
