# Production on AWS Mumbai, in the company account (ADR-019). Values that
# differ per person or come from Render live in terraform.tfvars (not in
# git); see the example. Sign in with: aws sso login --profile tijori-prod

terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # bucket comes from: terraform init "-backend-config=../../backend-production.hcl"
  backend "s3" {
    key          = "envs/production.tfstate"
    region       = "ap-south-1"
    profile      = "tijori-prod"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region  = "ap-south-1"
  profile = "tijori-prod"
  # Refuses to run in any other account, so a staging mix-up can't happen.
  allowed_account_ids = [var.account_id]
  default_tags {
    tags = {
      Project     = "tijori"
      Environment = "production"
      ManagedBy   = "terraform"
    }
  }
}

variable "account_id" {
  description = "The company AWS account (12 digits)."
  type        = string
}

variable "alert_email" {
  type = string
}

variable "image_tag" {
  type = string
}

variable "start_app" {
  type    = bool
  default = false
}

variable "serve_from_aws" {
  description = "false: app.tijori.in still points at Render. true on the switch-over night."
  type        = bool
  default     = false
}

variable "render_ips" {
  description = "Render's address for app.tijori.in while serve_from_aws is false."
  type        = list(string)
  default     = []
}

variable "run_daily_jobs" {
  description = "false during the rehearsal (no emails or reminders to real users from a copy). true on the switch-over night."
  type        = bool
  default     = false
}

variable "enable_migration_task" {
  type    = bool
  default = false
}

variable "migration_allows_wipe" {
  description = "true between the rehearsal and the final copy, so the copy task can empty RDS first. false after the move."
  type        = bool
  default     = false
}

variable "app_settings" {
  type    = map(string)
  default = {}
}

module "production" {
  source = "../../modules/environment"

  env            = "production"
  domain         = "app.tijori.in"
  manage_dns     = true
  serve_from_aws = var.serve_from_aws
  render_ips     = var.render_ips
  vpc_cidr       = "10.30.0.0/16"
  # A standby copy in a second data centre; backups kept 14 days.
  db_instance_class = "db.t4g.small"
  db_multi_az       = true
  # ap-south-1a/1b lacked db.t4g.small Multi-AZ capacity (2026-12-22): a
  # third database subnet lets RDS use ap-south-1c.
  db_subnet_count = 3
  # Raised to 2 on 2026-12-22: the first (failed) apply saved a different
  # password in the secret than the database got on the second apply.
  db_password_version = 2
  deletion_protection = true
  # GitHub's immutable form: owner@owner-id/name@repo-id (see deploy_role.tf).
  github_repo = "pgdhonde@137496222/Plot@1411638635"
  # Only "push to production" (develop:feat/tijori-full-app) may deploy.
  deploy_branch         = "feat/tijori-full-app"
  alert_email           = var.alert_email
  image_tag             = var.image_tag
  start_app             = var.start_app
  run_daily_jobs        = var.run_daily_jobs
  app_cpu               = 512   # 0.5 vCPU
  app_memory            = 1024  # 1 GB
  app_spot              = false # never Spot in production
  enable_migration_task = var.enable_migration_task
  migration_allows_wipe = var.migration_allows_wipe
  aws_profile           = "tijori-prod"
  app_settings          = var.app_settings
  # ADR-018 phase 5: the App Store Server API key (.p8), read from the
  # production secret (tijori/production/app). Purchases stay off until
  # TIJORI_APPLE_IAP = "on".
  extra_secret_keys = ["TIJORI_APPLE_PRIVATE_KEY"]
}

output "production" {
  value = module.production
}
