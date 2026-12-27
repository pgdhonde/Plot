# The server: HTTPS load balancer -> one ECS Fargate task (ADR-019).

data "aws_ecr_repository" "app" {
  name = var.ecr_repository
}

# ---- Secrets (values are filled in the AWS console, never in Terraform) ----

resource "aws_secretsmanager_secret" "app" {
  name                    = "tijori/${var.env}/app"
  description             = "JSON with keys: ${join(", ", concat(var.secret_keys, var.extra_secret_keys))}. Filled in the console (ADR-019)."
  recovery_window_in_days = 7
}

# ---- HTTPS certificate (DNS check: add the CNAME shown in ACM at BigRock) ----

resource "aws_acm_certificate" "app" {
  domain_name       = var.domain
  validation_method = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

# Waits until AWS sees the check record: created in Route 53 when manage_dns
# is on (once BigRock's NS records for the name are in place), otherwise
# added by hand.
resource "aws_acm_certificate_validation" "app" {
  certificate_arn         = aws_acm_certificate.app.arn
  validation_record_fqdns = var.manage_dns ? [for r in aws_route53_record.cert_validation : r.fqdn] : null
  timeouts {
    create = "2h"
  }
}

# ---- Load balancer ----

resource "aws_lb" "app" {
  name                       = local.name
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = aws_subnet.public[*].id
  security_groups            = [aws_security_group.alb.id]
  drop_invalid_header_fields = true
  enable_deletion_protection = var.deletion_protection
}

resource "aws_lb_target_group" "app" {
  name                 = local.name
  port                 = 8000
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 30

  health_check {
    path                = "/health"
    matcher             = "200"
    interval            = 15
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type = "redirect"
    redirect {
      protocol    = "HTTPS"
      port        = "443"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.app.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.app.certificate_arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# ---- Logs ----

resource "aws_cloudwatch_log_group" "app" {
  name              = "/tijori/${var.env}/app"
  retention_in_days = 30
}

# ---- Roles ----

data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

# Used by ECS to pull the image, write logs and read the secrets.
resource "aws_iam_role" "execution" {
  name               = "${local.name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "read_secrets" {
  statement {
    actions = ["secretsmanager:GetSecretValue"]
    resources = concat(
      [aws_secretsmanager_secret.app.arn, aws_secretsmanager_secret.db_password.arn],
      aws_secretsmanager_secret.migration[*].arn,
    )
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name   = "read-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.read_secrets.json
}

# The running server. Its only AWS calls are to its files bucket (files.tf,
# ADR-023); ECS Exec (the shell used for app.cli commands, like Render's
# shell) needs the permissions below.
resource "aws_iam_role" "task" {
  name               = "${local.name}-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

data "aws_iam_policy_document" "ecs_exec" {
  statement {
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "task_exec" {
  name   = "ecs-exec"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.ecs_exec.json
}

# ---- Task and service ----

locals {
  database_url = "postgresql+psycopg://tijori_app@${aws_db_instance.this.endpoint}/tijori?sslmode=require"

  app_environment = merge(
    {
      TIJORI_ENVIRONMENT        = var.env
      TIJORI_DATABASE_URL       = local.database_url
      TIJORI_TRUSTED_PROXY_HOPS = "1"
      # ADR-023: chunks of stream files go to this environment's bucket.
      # Whether new files use chunks is TIJORI_STREAM_FILES (app_settings).
      TIJORI_FILE_STORE  = "s3"
      TIJORI_FILE_BUCKET = aws_s3_bucket.files.bucket
    },
    var.app_settings,
  )

  app_secrets = concat(
    # libpq reads the password from PGPASSWORD; the URL has none.
    [{ name = "PGPASSWORD", valueFrom = aws_secretsmanager_secret.db_password.arn }],
    [for k in concat(var.secret_keys, var.extra_secret_keys) : { name = k, valueFrom = "${aws_secretsmanager_secret.app.arn}:${k}::" }],
  )

  log_options = {
    awslogs-group         = aws_cloudwatch_log_group.app.name
    awslogs-region        = local.region
    awslogs-stream-prefix = "app"
  }
}

resource "aws_ecs_cluster" "this" {
  name = local.name
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
  # No default strategy: the daily jobs and the migration task keep
  # launch_type = "FARGATE" (normal, not Spot).
}

resource "aws_ecs_task_definition" "app" {
  family                   = local.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.app_cpu
  memory                   = var.app_memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn
  # Releases register newer revisions from this one; keep old ones.
  skip_destroy = true

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = "app"
    image        = "${data.aws_ecr_repository.app.repository_url}:${var.image_tag}"
    essential    = true
    portMappings = [{ containerPort = 8000, protocol = "tcp" }]
    environment  = [for k, v in local.app_environment : { name = k, value = v }]
    secrets      = local.app_secrets
    stopTimeout  = 30
    linuxParameters = {
      initProcessEnabled = true
    }
    logConfiguration = {
      logDriver = "awslogs"
      options   = local.log_options
    }
  }])
}

resource "aws_ecs_service" "app" {
  name                               = local.name
  cluster                            = aws_ecs_cluster.this.id
  task_definition                    = aws_ecs_task_definition.app.arn
  desired_count                      = var.start_app ? 1 : 0
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  health_check_grace_period_seconds  = 60
  enable_execute_command             = true

  capacity_provider_strategy {
    capacity_provider = var.app_spot ? "FARGATE_SPOT" : "FARGATE"
    weight            = 1
  }
  # Needed to switch capacity provider in place (a rolling restart, no gap).
  force_new_deployment = true

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = 8000
  }

  # The Release workflow moves the service to each new image (ADR-019).
  lifecycle {
    ignore_changes = [task_definition]
  }

  depends_on = [aws_lb_listener.https, aws_ecs_cluster_capacity_providers.this]
}
