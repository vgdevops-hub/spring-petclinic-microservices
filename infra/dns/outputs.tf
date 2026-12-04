output "hostname" {
  description = "Public address of the application"
  value       = local.hostname
}

output "zone_id" {
  value = data.aws_route53_zone.main.zone_id
}

output "certificate_arn" {
  description = "Used by the Ingress (only returned once validation has completed)"
  value       = aws_acm_certificate_validation.app.certificate_arn
}
