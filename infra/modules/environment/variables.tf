variable "env" {
  description = "staging or production"
  type        = string
  validation {
    condition     = contains(["staging", "production"], var.env)
    error_message = "env must be staging or production."
  }
}

variable "domain" {
  description = "Address users open, e.g. staging.tijori.in. A CNAME at BigRock points it at the load balancer."
  type        = string
}

variable "manage_dns" {
  description = "Route 53 holds DNS for domain (BigRock delegates it with NS records). Creates the certificate check record and the address automatically."
  type        = bool
  default     = false
}

variable "serve_from_aws" {
  description = "With manage_dns: true points the address at the load balancer. false keeps it on render_ips (production before its switch-over night)."
  type        = bool
  default     = true
}

variable "render_ips" {
  description = "Where the address points while serve_from_aws is false (Render's IP for the domain)."
  type        = list(string)
  default     = []
}

variable "vpc_cidr" {
  description = "Private address range for this environment's network."
  type        = string
}

variable "db_subnet_count" {
  description = "Private (database-only) subnets, one per Availability Zone. 3 lets RDS use any Mumbai zone when one lacks capacity."
  type        = number
  default     = 2
  validation {
    condition     = var.db_subnet_count >= 2 && var.db_subnet_count <= 3
    error_message = "db_subnet_count must be 2 or 3."
  }
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_multi_az" {
  description = "A standby copy in a second data centre. Production: true."
  type        = bool
}

variable "db_password_version" {
  description = "Raise by 1 to set a new random database password (written to RDS and Secrets Manager, never to state)."
  type        = number
  default     = 1
}

variable "deletion_protection" {
  description = "Protects the database and load balancer from being deleted."
  type        = bool
  default     = true
}

variable "alert_email" {
  description = "Where alarms and failed daily jobs are emailed (confirm the AWS email once)."
  type        = string
}

variable "github_repo" {
  description = "Repository allowed to deploy, as GitHub writes it in the OIDC subject: owner@owner-id/name@repo-id (immutable form) or owner/name."
  type        = string
}

variable "deploy_branch" {
  description = "The only branch whose Release run may deploy this environment."
  type        = string
}

variable "ecr_repository" {
  type    = string
  default = "tijori-backend"
}

variable "image_tag" {
  description = "Commit SHA of the image in ECR used for Terraform's own task revision. Releases deploy newer ones."
  type        = string
}

variable "start_app" {
  description = "false: everything is built but no server runs (fill secrets and copy the database first)."
  type        = bool
  default     = false
}

variable "app_cpu" {
  type    = number
  default = 512
}

variable "app_memory" {
  type    = number
  default = 1024
}

variable "app_spot" {
  description = "true: the web server runs on Fargate Spot (about 70% cheaper; AWS may restart it with 2 minutes' notice). Staging only, never production."
  type        = bool
  default     = false
}

variable "app_settings" {
  description = "Non-secret TIJORI_* settings (copy from the Render service). Never put secrets here."
  type        = map(string)
  default     = {}
  validation {
    condition = alltrue([
      for k in keys(var.app_settings) :
      !can(regex("SECRET|PASSWORD|API_KEY|PRIVATE_KEY|CREDENTIALS|DATABASE_URL", k))
    ])
    error_message = "Secrets and the database URL don't belong in app_settings; use the Secrets Manager secret."
  }
}

variable "secret_keys" {
  description = "Keys read from the tijori/<env>/app secret (JSON) into the server's settings."
  type        = list(string)
  default = [
    "TIJORI_JWT_SECRET",
    "TIJORI_CONSENT_SUBJECT_SECRET",
    "TIJORI_SMTP_USERNAME",
    "TIJORI_SMTP_PASSWORD",
    "TIJORI_TWOFACTOR_API_KEY",
    "TIJORI_PLAY_CREDENTIALS_JSON",
    "TIJORI_FCM_CREDENTIALS_JSON",
    # ADR-024: SHA-256 of the App Store review code; "" when no review is on.
    # Add the key to the secret before applying: a listed key that's
    # missing stops the server starting.
    "TIJORI_REVIEW_CODE_SHA256",
  ]
}

variable "extra_secret_keys" {
  description = "More keys from the tijori/<env>/app secret, for this environment only (e.g. TIJORI_APPLE_PRIVATE_KEY on staging before the Apple launch, ADR-018 phase 5). Add each key to the secret before applying: a listed key that's missing stops the server starting."
  type        = list(string)
  default     = []
  validation {
    condition     = length(setintersection(var.extra_secret_keys, var.secret_keys)) == 0
    error_message = "A key in extra_secret_keys is already in secret_keys."
  }
}

variable "smtp_port" {
  description = "Outgoing email port the server may use."
  type        = number
  default     = 587
}

variable "run_daily_jobs" {
  description = "With start_app: run the daily jobs. Production keeps this false during its rehearsal, so a copy of real data never emails or reminds real users."
  type        = bool
  default     = true
}

variable "daily_jobs" {
  description = "app.cli commands run once a day; cron in India time (Asia/Kolkata)."
  type = map(object({
    command = string
    cron    = string
  }))
  default = {
    plan-upkeep    = { command = "plan-upkeep", cron = "cron(0 6 * * ? *)" }
    partner-upkeep = { command = "partner-upkeep", cron = "cron(15 6 * * ? *)" }
    # ADR-017 slice 4: fetch portal firms' staff keys again; email the day's list.
    partner-keys-refresh = { command = "partner-keys-refresh", cron = "cron(30 6 * * ? *)" }
    send-reminders       = { command = "send-reminders", cron = "cron(0 8 * * ? *)" }
    # ADR-023: unfinished chunked uploads, and chunks of deleted files.
    file-upkeep = { command = "file-upkeep", cron = "cron(45 6 * * ? *)" }
  }
}

variable "migration_allows_wipe" {
  description = "Lets the copy task empty RDS first (production rehearsal, then the final copy). Never on staging. false again after the move."
  type        = bool
  default     = false
}

variable "aws_profile" {
  description = "The sign-in profile printed in helper commands (tijori, or tijori-prod for production)."
  type        = string
  default     = "tijori"
}

variable "enable_migration_task" {
  description = "Adds the one-off task that copies the Render database into RDS (ADR-019). Turn off after the move."
  type        = bool
  default     = false
}
