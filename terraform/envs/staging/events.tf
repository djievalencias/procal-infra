module "events" {
  source      = "../../modules/sns-sqs"
  name_prefix = local.name_prefix
  queues      = var.queues
}