resource "aws_route53_record" "maps" {
  zone_id = data.terraform_remote_state.shared.outputs.private_zone_id
  type    = "A"
  ttl     = 300
  name    = "${local.name_prefix}.private.devopsinstitute.id"
  records = [module.maps_ec2.private_ip]
}

resource "aws_route53_record" "dora" {
  zone_id = data.terraform_remote_state.shared.outputs.private_zone_id
  type    = "A"
  ttl     = 300
  name    = "${local.name_prefix}-api.private.devopsinstitute.id"
  records = [module.dora_ec2.private_ip]
}