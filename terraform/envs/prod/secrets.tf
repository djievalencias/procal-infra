module "secrets" {
  source      = "../../modules/secrets"
  name_prefix = local.name_prefix
  secrets     = var.secrets
}
