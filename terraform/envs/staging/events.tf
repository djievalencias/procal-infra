module "events" {
  source = "../../modules/sns-sqs"
  env    = var.env
}