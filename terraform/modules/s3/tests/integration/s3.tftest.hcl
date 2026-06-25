# Integration test for modules/s3 — proves real bucket creation, versioning, SSE, and public-access-block.
# NOTE: bucket name is globally unique. If a run crashes mid-destroy, delete the bucket manually before re-running.
#
# Run (real AWS, creates+destroys):
#   AWS_REGION=ap-southeast-3 AWS_PROFILE=092201262369_AWS-Learners-Permission \
#     terraform -chdir=terraform/modules/s3 test -test-directory=tests/integration

provider "aws" {}

variables {
  bucket_name   = "group5-procal-inttest-s3"
  force_destroy = true
}

run "bucket_created" {
  command = apply

  assert {
    condition     = aws_s3_bucket.this.id != ""
    error_message = "bucket id must be non-empty after apply."
  }

  assert {
    condition     = aws_s3_bucket.this.id == "group5-procal-inttest-s3"
    error_message = "bucket id must match bucket_name."
  }
}

run "versioning_enabled" {
  command = apply

  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "versioning must be Enabled."
  }
}

run "sse_configured" {
  command = apply

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "default SSE must be AES256."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this.rule).bucket_key_enabled == true
    error_message = "bucket_key_enabled must be true."
  }
}

run "public_access_blocked" {
  command = apply

  assert {
    condition     = aws_s3_bucket_public_access_block.this.block_public_acls == true
    error_message = "block_public_acls must be true."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.block_public_policy == true
    error_message = "block_public_policy must be true."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.ignore_public_acls == true
    error_message = "ignore_public_acls must be true."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.restrict_public_buckets == true
    error_message = "restrict_public_buckets must be true."
  }
}
