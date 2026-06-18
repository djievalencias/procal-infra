module "secrets" {
  source = "../../modules/secrets"
  env    = var.env
  tags   = var.tags
}