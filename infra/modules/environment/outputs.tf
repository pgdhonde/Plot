output "load_balancer_dns" {
  description = "Point the domain's CNAME at BigRock to this."
  value       = aws_lb.app.dns_name
}

output "certificate_validation_records" {
  description = "Add each as a CNAME at BigRock so AWS can issue the HTTPS certificate."
  value = [for o in aws_acm_certificate.app.domain_validation_options : {
    name  = o.resource_record_name
    type  = o.resource_record_type
    value = o.resource_record_value
  }]
}

output "name_servers" {
  description = "Add each as an NS record for this name at BigRock (manage_dns only)."
  value       = var.manage_dns ? aws_route53_zone.app[0].name_servers : null
}

output "deploy_role_arn" {
  description = "GitHub repository variable for the Release workflow."
  value       = aws_iam_role.deploy.arn
}

output "cluster" {
  value = aws_ecs_cluster.this.name
}

output "service" {
  value = aws_ecs_service.app.name
}

output "app_secret_name" {
  description = "Fill this secret in the console (JSON with the keys in its description)."
  value       = aws_secretsmanager_secret.app.name
}

output "migration_secret_name" {
  value = var.enable_migration_task ? aws_secretsmanager_secret.migration[0].name : null
}

output "run_migration_command" {
  description = "Runs the one-off copy (only while enable_migration_task is true)."
  value = var.enable_migration_task ? join(" ", [
    "aws ecs run-task --profile tijori --region ${local.region}",
    "--cluster ${aws_ecs_cluster.this.name}",
    "--task-definition ${aws_ecs_task_definition.migrate[0].family}",
    "--launch-type FARGATE",
    "--network-configuration \"awsvpcConfiguration={subnets=[${join(",", aws_subnet.public[*].id)}],securityGroups=[${aws_security_group.migrate[0].id}],assignPublicIp=ENABLED}\"",
  ]) : null
}
