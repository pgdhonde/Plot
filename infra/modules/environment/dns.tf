# DNS for this environment's own address (e.g. staging.tijori.in) in Route 53
# (ADR-019). BigRock keeps tijori.in and only hands this one name over, with
# NS records pointing at the name servers below. BigRock's panel can't hold
# the certificate's check record (it appends ".tijori.in" to the value), so
# Route 53 holds it and Terraform creates it.

resource "aws_route53_zone" "app" {
  count   = var.manage_dns ? 1 : 0
  name    = var.domain
  comment = "Delegated from BigRock with NS records (ADR-019)"
}

resource "aws_route53_record" "cert_validation" {
  for_each = var.manage_dns ? {
    for o in aws_acm_certificate.app.domain_validation_options : o.domain_name => o
  } : {}

  zone_id         = aws_route53_zone.app[0].zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 300
  allow_overwrite = true
}

# The address itself, pointing at the load balancer.
resource "aws_route53_record" "app" {
  count   = var.manage_dns ? 1 : 0
  zone_id = aws_route53_zone.app[0].zone_id
  name    = var.domain
  type    = "A"

  alias {
    name                   = aws_lb.app.dns_name
    zone_id                = aws_lb.app.zone_id
    evaluate_target_health = false
  }
}
