# base.pkr.hcl — shared Packer configuration for all procal service AMIs.
#
# Every per-service template (dora/maps.pkr.hcl) reuses the
# variables, plugins, and the locals defined here. Images are Amazon Linux 2023
# on x86_64, built over the SSM communicator (NOT ssh) so no inbound
# port 22 or key pair is needed — the build instance is reached through SSM.

packer {
  required_version = ">= 1.10.0"

  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = ">= 1.3.0"
    }
    ansible = {
      source  = "github.com/hashicorp/ansible"
      version = ">= 1.1.0"
    }
  }
}

# --- Common build variables -------------------------------------------------
variable "region" {
  type        = string
  default     = "ap-southeast-3"
  description = "AWS region (Jakarta) — the whole estate lives here."
}

variable "instance_type" {
  type        = string
  default     = "t3.small"
  description = "x86_64/x86 build instance type."
}

variable "ami_arch" {
  type    = string
  default = "x86_64"
}

variable "env" {
  type        = string
  default     = "staging"
  description = "Target environment label baked into AMI tags (staging | prod | shared)."
}

variable "service" {
  type        = string
  default     = ""
  description = "Service name passed by the bake-amis loop (templates hardcode their own; declared so -var service=... is valid)."
}

variable "ssh_username" {
  type        = string
  default     = "ec2-user"
  description = "Default AL2023 user; used by the ansible provisioner's local connection."
}

# --- Source AMI lookup: latest Amazon Linux 2023, x86_64 ---------------------
# Per-service templates reference this data source via the shared filters below.
data "amazon-ami" "al2023_x86_64" {
  filters = {
    name                = "al2023-ami-2023.*-kernel-6.1-x86_64"
    architecture        = "x86_64"
    root-device-type    = "ebs"
    virtualization-type = "hvm"
  }
  owners      = ["amazon"]
  most_recent = true
  region      = var.region
}

# Timestamp suffix so every bake produces a uniquely-named AMI.
locals {
  timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())
  common_tags = {
    Project   = "procal"
    ManagedBy = "packer"
    Arch      = "x86_64"
    BaseOS    = "al2023"
  }
}
