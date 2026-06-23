# A generic, secure-by-default S3 bucket. Hardening (block-public-access,
# TLS-only policy, encryption) is always on. Behaviour that legitimately varies
# per bucket is exposed as CAPABILITY flags — there is no "bucket type" switch;
# the caller expresses intent by passing these values.

variable "bucket_name" {
  description = "Globally-unique S3 bucket name."
  type        = string
}

variable "versioning" {
  description = "Enable object versioning (recommended for anything you can't lose)."
  type        = bool
  default     = true
}

variable "kms" {
  description = "Use SSE-KMS (aws/s3 managed key) instead of SSE-S3 (AES256)."
  type        = bool
  default     = false
}

variable "noncurrent_version_expiration_days" {
  description = "Expire noncurrent object versions after N days. 0 disables the lifecycle rule (keep every version)."
  type        = number
  default     = 0
}

variable "force_destroy" {
  description = "Allow Terraform to delete a non-empty bucket on destroy. Keep false for anything important."
  type        = bool
  default     = false
}