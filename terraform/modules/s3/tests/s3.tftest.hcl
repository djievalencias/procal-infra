mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
}

variables {
  bucket_name = "group5-procal-test-bucket"
}

# Security invariants that must NEVER drift: block-public-access all-on.
run "blocks_all_public_access" {
  command = plan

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

# Defaults: versioning enabled, SSE-S3 (AES256), no lifecycle rule.
run "secure_defaults" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this.bucket == "group5-procal-test-bucket"
    error_message = "bucket name drifted."
  }
  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "versioning should default to Enabled."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "default encryption should be AES256 (SSE-S3) when kms = false."
  }
  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this) == 0
    error_message = "no lifecycle rule should exist when noncurrent_version_expiration_days = 0."
  }
}

# kms = true switches the encryption algorithm to aws:kms.
run "kms_encryption" {
  command = plan

  variables {
    kms = true
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "kms = true should select aws:kms."
  }
}

# A positive expiry value creates exactly one lifecycle rule.
run "lifecycle_when_requested" {
  command = plan

  variables {
    noncurrent_version_expiration_days = 30
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this) == 1
    error_message = "a lifecycle rule should exist when noncurrent_version_expiration_days > 0."
  }
  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration[0].noncurrent_days == 30
    error_message = "lifecycle expiry days should match the input."
  }
}