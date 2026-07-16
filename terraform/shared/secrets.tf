module "secrets" {
  source      = "../modules/secrets"
  name_prefix = var.name_prefix
  secrets     = var.secrets
}
