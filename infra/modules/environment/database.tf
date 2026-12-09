# RDS PostgreSQL 17 (same major version as Render), private, encrypted,
# TLS only, 14-day backups with point-in-time restore (ADR-019).

resource "aws_db_subnet_group" "this" {
  name       = local.name
  subnet_ids = aws_subnet.private[*].id
}

resource "aws_db_parameter_group" "this" {
  name   = "${local.name}-pg17"
  family = "postgres17"

  # A static setting: AWS applies it at the next restart (it's also the
  # PostgreSQL 17 default on RDS, so TLS is already required).
  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "pending-reboot"
  }
}

# A new random password only when db_password_version goes up. It's written
# to RDS and to Secrets Manager with write-only arguments: never in state.
ephemeral "random_password" "db" {
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "db_password" {
  name                    = "tijori/${var.env}/db-password"
  description             = "Password of the tijori_app database user (managed by Terraform, ADR-019)."
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "db_password" {
  secret_id                = aws_secretsmanager_secret.db_password.id
  secret_string_wo         = ephemeral.random_password.db.result
  secret_string_wo_version = var.db_password_version
}

resource "aws_db_instance" "this" {
  identifier     = local.name
  engine         = "postgres"
  engine_version = "17"
  instance_class = var.db_instance_class

  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name             = "tijori"
  username            = "tijori_app"
  password_wo         = ephemeral.random_password.db.result
  password_wo_version = var.db_password_version

  multi_az               = var.db_multi_az
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  parameter_group_name   = aws_db_parameter_group.this.name
  ca_cert_identifier     = "rds-ca-rsa2048-g1"

  # Backups at 00:30 IST, maintenance Monday 01:30 IST (both UTC here).
  backup_retention_period    = 14
  backup_window              = "19:00-19:30"
  maintenance_window         = "sun:20:00-sun:20:30"
  copy_tags_to_snapshot      = true
  auto_minor_version_upgrade = true
  apply_immediately          = false

  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.name}-final"

  lifecycle {
    postcondition {
      condition     = !self.publicly_accessible
      error_message = "The database must never be reachable from the internet (ADR-019)."
    }
  }
}
