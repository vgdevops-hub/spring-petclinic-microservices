# Registering a domain in Route 53 creates this hosted zone automatically
data "aws_route53_zone" "main" {
  name         = var.domain_name
  private_zone = false
}

locals {
  hostname = "${var.app_host}.${var.domain_name}"
}

# Free public certificate for the application host name
resource "aws_acm_certificate" "app" {
  domain_name       = local.hostname
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

# ACM proves you own the name by looking for this CNAME record
resource "aws_route53_record" "validation" {
  for_each = {
    for o in aws_acm_certificate.app.domain_validation_options : o.domain_name => {
      name   = o.resource_record_name
      type   = o.resource_record_type
      record = o.resource_record_value
    }
  }

  zone_id         = data.aws_route53_zone.main.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "app" {
  certificate_arn         = aws_acm_certificate.app.arn
  validation_record_fqdns = [for r in aws_route53_record.validation : r.fqdn]
}
