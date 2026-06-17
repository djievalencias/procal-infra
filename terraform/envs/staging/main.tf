# envs/staging — composition for the staging environment.
#
# Staging has NO load balancers and NO ASGs. It is TWO single private EC2
# instances — maps (:5173) and dora (:8000) — reached over a VPN into the VPC.
# Route 53 (private zone) points straight at each instance's private IP and
# clients hit them directly over HTTP. RDS (Single-AZ) is the data tier.
#
# Shared learner VPC / subnets / SGs / zones are REFERENCED via remote state
# (consumed as local.s.X); group5-procal resources are PROVISIONED here.

data "terraform_remote_state" "shared" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "procal/shared/terraform.tfstate"
    region = "ap-southeast-3"
  }
}

locals {
  s    = data.terraform_remote_state.shared.outputs
  env  = var.env
  tags = { Project = "procal", Environment = var.env, ManagedBy = "terraform" }
}

# ---------------------------------------------------------------------------
# Per-env customer-managed IAM policies. AWS-managed attaches are denied on the
# Learners account, so the instance roles get scoped customer-managed policies:
#   - secret-manager: read the staging RDS secret.
#   - sqs: send/receive on the boots notifications queue.
# ---------------------------------------------------------------------------
resource "aws_iam_policy" "secret_manager" {
  name        = "group5-procal-${local.env}-secret-manager-policy"
  description = "Read the staging RDS Secrets Manager secret."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "arn:aws:secretsmanager:*:*:secret:group5-procal-${local.env}-rds-sm*"
      }
    ]
  })

  tags = merge(local.tags, { Name = "group5-procal-${local.env}-secret-manager-policy" })
}

resource "aws_iam_policy" "sqs" {
  name        = "group5-procal-${local.env}-sqs-policy"
  description = "Send/receive on the boots notifications SQS queue."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes",
        ]
        # The boots queue is the SHARED event backbone (messaging module runs with
        # env="shared"), so it is group5-procal-shared-boots-notifications — not per-env.
        Resource = "arn:aws:sqs:*:*:group5-procal-shared-boots-notifications*"
      }
    ]
  })

  tags = merge(local.tags, { Name = "group5-procal-${local.env}-sqs-policy" })
}

# ---------------------------------------------------------------------------
# Per-service instance IAM roles (maps, dora). Each carries the mandatory
# permissions boundary (set inside the module) and the four customer-managed
# policies below.
# ---------------------------------------------------------------------------
module "instance_iam" {
  source   = "../../modules/instance-iam"
  for_each = toset(["maps", "dora"])

  env     = local.env
  service = each.key
  policy_arns = [
    local.s.ssm_access_policy_arn,
    local.s.artifacts_policy_arn,
    aws_iam_policy.secret_manager.arn,
    aws_iam_policy.sqs.arn,
  ]
  tags = local.tags
}

# ---------------------------------------------------------------------------
# AMIs — resolve from /group5-procal/staging/ami/<svc> (published by bake-amis),
# with an optional var override (set maps_ami_id/dora_ami_id to pin an image).
# ---------------------------------------------------------------------------
data "aws_ssm_parameter" "maps_ami" {
  count = var.maps_ami_id == "" ? 1 : 0
  name  = "/group5-procal/${local.env}/ami/maps"
}

data "aws_ssm_parameter" "dora_ami" {
  count = var.dora_ami_id == "" ? 1 : 0
  name  = "/group5-procal/${local.env}/ami/dora"
}

locals {
  maps_ami = var.maps_ami_id != "" ? var.maps_ami_id : data.aws_ssm_parameter.maps_ami[0].value
  dora_ami = var.dora_ami_id != "" ? var.dora_ami_id : data.aws_ssm_parameter.dora_ami[0].value
}

# ---------------------------------------------------------------------------
# maps box — runs maps (:5173). Private; reached over the VPN into the VPC.
# ---------------------------------------------------------------------------
resource "aws_instance" "maps" {
  ami                         = local.maps_ami
  instance_type               = var.maps_instance_type
  subnet_id                   = local.s.staging_private_subnet_ids[0]
  vpc_security_group_ids      = [local.s.sg_staging_maps_id]
  associate_public_ip_address = false
  key_name                    = "Group2-aform-dedrick-keypair"
  iam_instance_profile        = module.instance_iam["maps"].instance_profile_name

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  # service/env are the lowercase tags the deploy pipeline's `ssm send-command
  # --targets` matches on (prod gets these from the service-asg module; staging
  # sets them here). Without them the staging deploy matches zero instances.
  tags = merge(local.tags, { Name = "group5-procal-${local.env}-maps-ec2", service = "maps", env = local.env })
}

# ---------------------------------------------------------------------------
# dora box — runs dora (:8000). Private; reached over the VPN into the VPC.
# ---------------------------------------------------------------------------
resource "aws_instance" "dora" {
  ami                         = local.dora_ami
  instance_type               = var.dora_instance_type
  subnet_id                   = local.s.staging_private_subnet_ids[0]
  vpc_security_group_ids      = [local.s.sg_staging_dora_id]
  associate_public_ip_address = false
  key_name                    = "Group2-aform-dedrick-keypair"
  iam_instance_profile        = module.instance_iam["dora"].instance_profile_name

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  # service/env: SSM deploy-targeting tags (see the maps instance above).
  tags = merge(local.tags, { Name = "group5-procal-${local.env}-dora-ec2", service = "dora", env = local.env })
}

# ---------------------------------------------------------------------------
# RDS (Single-AZ in staging).
# ---------------------------------------------------------------------------
module "data" {
  source             = "../../modules/data"
  env                = local.env
  subnet_ids         = local.s.staging_private_subnet_ids
  security_group_ids = [local.s.sg_staging_rds_id]
  instance_class     = var.rds_instance_class
  multi_az           = false
  allocated_storage  = var.rds_allocated_storage
  tags               = local.tags
}

# ---------------------------------------------------------------------------
# DNS — private-zone A records straight at each box's private IP. Resolvable
# everywhere, but only routable from inside the VPC / over the VPN.
# ---------------------------------------------------------------------------
resource "aws_route53_record" "maps" {
  zone_id = local.s.private_zone_id
  name    = "group5-procal-${local.env}.private.devopsinstitute.id"
  type    = "A"
  ttl     = 300
  records = [aws_instance.maps.private_ip]
}

resource "aws_route53_record" "dora" {
  zone_id = local.s.private_zone_id
  name    = "group5-procal-${local.env}-api.private.devopsinstitute.id"
  type    = "A"
  ttl     = 300
  records = [aws_instance.dora.private_ip]
}
