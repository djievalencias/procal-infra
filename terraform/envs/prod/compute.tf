# compute.tf — app compute for the PROD environment.
#
# P2: add the maps + dora ASGs here via module.service-asg (launch template +
# user_data + target group + scaling).
#
# boots Lambda — the module is BUILT + tested (../../modules/boots, owned by P1).
# Left COMMENTED until P3's sns-sqs queue + the SMTP secret exist and are exported
# from the shared outputs. Uncomment then — nothing else changes: the function is
# created with a placeholder zip and lifecycle.ignore_changes keeps the
# boots-learner-5 pipeline (`update-function-code`) as the owner of the CODE.
#
# module "boots" {
#   source          = "../../modules/boots"
#   env             = local.env
#   queue_arn       = local.s.boots_queue_arn        # P3: output of modules/sns-sqs
#   smtp_secret_arn = local.s.boots_smtp_secret_arn  # P3: output of shared/secrets.tf
# }
