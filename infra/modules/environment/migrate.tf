# One-off copy of the Render database into RDS (ADR-019), run inside AWS so
# no copy ever lands on a laptop. Streams pg_dump straight into pg_restore,
# then compares row counts per table (names and numbers only in the logs).
# It refuses to run if RDS already has tables. Only exists while
# enable_migration_task is true.

resource "aws_secretsmanager_secret" "migration" {
  count                   = var.enable_migration_task ? 1 : 0
  name                    = "tijori/${var.env}/migration"
  description             = "JSON with key SOURCE_DATABASE_URL: the Render database's External URL. Delete after the move."
  recovery_window_in_days = 7
}

resource "aws_security_group" "migrate" {
  count       = var.enable_migration_task ? 1 : 0
  name        = "${local.name}-migrate"
  description = "One-off copy task: out to the Render and RDS databases, and to pull its image"
  vpc_id      = aws_vpc.this.id
}

resource "aws_vpc_security_group_egress_rule" "migrate_postgres" {
  count             = var.enable_migration_task ? 1 : 0
  security_group_id = aws_security_group.migrate[0].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 5432
  to_port           = 5432
}

resource "aws_vpc_security_group_egress_rule" "migrate_https" {
  count             = var.enable_migration_task ? 1 : 0
  security_group_id = aws_security_group.migrate[0].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "db_from_migrate" {
  count                        = var.enable_migration_task ? 1 : 0
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_security_group.migrate[0].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

locals {
  count_sql = <<-SQL
    SELECT table_name || ' ' || (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text
    FROM information_schema.tables
    WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
    ORDER BY table_name
  SQL

  migrate_script = <<-SH
    set -eu
    TARGET="host=$DB_HOST port=5432 dbname=tijori user=tijori_app sslmode=require"
    # Emptying RDS first (production rehearsal only) needs both the Terraform
    # switch (WIPE_ALLOWED) and the exact environment name in the run.
    if [ "$${WIPE_RDS_FIRST:-}" != "" ]; then
      if [ "$WIPE_ALLOWED" != "true" ] || [ "$WIPE_RDS_FIRST" != "wipe-$ENV_NAME" ]; then
        echo "STOP: emptying RDS is not allowed here; nothing changed."
        exit 5
      fi
      echo "Emptying the RDS database (rehearsal copy)..."
      psql "$TARGET" -v ON_ERROR_STOP=1 -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;"
    fi
    tables=$(psql "$TARGET" -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'")
    if [ "$tables" != "0" ]; then
      echo "STOP: the RDS database already has $tables tables; nothing copied."
      exit 3
    fi
    echo "Counting rows in the source..."
    psql "$SOURCE_DATABASE_URL" -Atc "$COUNT_SQL" > /tmp/source.txt
    echo "Copying..."
    pg_dump --format=custom --no-owner --no-privileges "$SOURCE_DATABASE_URL" \
      | pg_restore --no-owner --no-privileges --exit-on-error --single-transaction -d "$TARGET"
    echo "Counting rows in RDS..."
    psql "$TARGET" -Atc "$COUNT_SQL" > /tmp/target.txt
    if diff /tmp/source.txt /tmp/target.txt; then
      cat /tmp/target.txt
      echo "COPY OK: every table has the same number of rows."
    else
      echo "STOP: row counts differ (see above)."
      exit 4
    fi
  SH
}

resource "aws_ecs_task_definition" "migrate" {
  count                    = var.enable_migration_task ? 1 : 0
  family                   = "${local.name}-migrate"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = aws_iam_role.execution.arn

  container_definitions = jsonencode([{
    name = "migrate"
    # PostgreSQL 17 client tools, pinned by digest.
    image     = "public.ecr.aws/docker/library/postgres@sha256:97fb53376be3e4fb1a8a61421daa69dcc3bf2fa39bda3259f5245f9a455af1a9"
    essential = true
    command   = ["sh", "-c", local.migrate_script]
    environment = [
      { name = "DB_HOST", value = aws_db_instance.this.address },
      { name = "COUNT_SQL", value = local.count_sql },
      { name = "ENV_NAME", value = local.name },
      { name = "WIPE_ALLOWED", value = tostring(var.migration_allows_wipe) },
    ]
    secrets = [
      { name = "PGPASSWORD", valueFrom = aws_secretsmanager_secret.db_password.arn },
      { name = "SOURCE_DATABASE_URL", valueFrom = "${aws_secretsmanager_secret.migration[0].arn}:SOURCE_DATABASE_URL::" },
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options   = merge(local.log_options, { awslogs-stream-prefix = "migrate" })
    }
  }])
}
