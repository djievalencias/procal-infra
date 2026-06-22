# tflint config — terraform + AWS rulesets.
# Run: tflint --init && tflint --recursive --config "$(pwd)/.tflint.hcl"
# (absolute --config is required so subdirs inherit this file during recursion)
config {
  call_module_type = "all"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.31.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}

# Modules intentionally omit required_version; version constraints live in the root
# configs (shared/, envs/staging, envs/prod, bootstrap) that call each module.
rule "terraform_required_version" {
  enabled = false
}

# Provider version constraints belong in root configs, not in reusable child modules.
# Each module/ dir is consumed by a root that pins provider versions in required_providers.
rule "terraform_required_providers" {
  enabled = false
}

# modules/ci-oidc var "bitbucket_workspace_uuid" is intentionally kept as a
# pass-through / documentation stub (description: "kept for reference/tagging").
rule "terraform_unused_declarations" {
  enabled = false
}
