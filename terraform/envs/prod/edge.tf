resource "aws_acm_certificate" "intalb" {
  domain_name       = "group5-procal-intalb.devopsinstitute.id"
  validation_method = "DNS"
  tags              = merge(var.tags, { Name = "${local.name_prefix}-intalb-cert" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "intalb_cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.intalb.domain_validation_options : dvo.domain_name => {
      name    = dvo.resource_record_name
      type    = dvo.resource_record_type
      records = [dvo.resource_record_value]
    }
  }

  zone_id         = local.s.public_zone_id
  name            = each.value.name
  type            = each.value.type
  records         = each.value.records
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "intalb" {
  certificate_arn         = aws_acm_certificate.intalb.arn
  validation_record_fqdns = [for record in aws_route53_record.intalb_cert_validation : record.fqdn]
}

resource "aws_route53_zone" "intalb_private" {
  name = "group5-procal-intalb.devopsinstitute.id"
  vpc {
    vpc_id = local.s.vpc_id
  }
}