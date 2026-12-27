# Staging on AWS Mumbai (ADR-019). Values that differ per person or that
# come from Render live in terraform.tfvars (not in git); see the example.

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

  # bucket comes from: terraform init -backend-config=../../backend.hcl
  backend "s3" {
    key          = "envs/staging.tfstate"
    region       = "ap-south-1"
    profile      = "tijori"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region  = "ap-south-1"
  profile = "tijori"
  default_tags {
    tags = {
      Project     = "tijori"
      Environment = "staging"
      ManagedBy   = "terraform"
    }
  }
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

variable "enable_migration_task" {
  type    = bool
  default = false
}

variable "app_settings" {
  type    = map(string)
  default = {}
}

module "staging" {
  source = "../../modules/environment"

  env                 = "staging"
  domain              = "staging.tijori.in"
  manage_dns          = true
  vpc_cidr            = "10.20.0.0/16"
  db_multi_az         = false
  deletion_protection = true
  # GitHub's immutable form: owner@owner-id/name@repo-id (see deploy_role.tf).
  github_repo   = "pgdhonde@137496222/Plot@1411638635"
  deploy_branch = "develop"
  alert_email   = var.alert_email
  image_tag     = var.image_tag
  start_app     = var.start_app
  # Cost (14 Dec 2026): peak use was 37% of 0.5 vCPU and ~130 MB of 1 GB.
  app_cpu               = 256 # 0.25 vCPU
  app_memory            = 512 # 0.5 GB
  app_spot              = true
  enable_migration_task = var.enable_migration_task
  app_settings          = var.app_settings
  # ADR-018 phase 5: the App Store Server API key (.p8), staging only until
  # the Apple launch. Add it to tijori/staging/app before applying.
  extra_secret_keys = ["TIJORI_APPLE_PRIVATE_KEY"]
}

output "staging" {
  value = module.staging
}
