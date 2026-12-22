# PRODUCTION (company account, ADR-019): the image registry and the GitHub
# sign-in (OIDC) that lets the production Release run deploy without stored
# keys. Same as infra/foundation, but in the company account ("tijori-prod"),
# so nothing the staging account can do reaches production.

terraform {
  required_version = ">= 1.11.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  # bucket comes from: terraform init "-backend-config=../../backend-production.hcl"
  backend "s3" {
    key          = "foundation.tfstate"
    region       = "ap-south-1"
    profile      = "tijori-prod"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region  = "ap-south-1"
  profile = "tijori-prod"
  default_tags {
    tags = { Project = "tijori", Environment = "production", ManagedBy = "terraform" }
  }
}

resource "aws_ecr_repository" "app" {
  name                 = "tijori-backend"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration {
    scan_on_push = true
  }
  encryption_configuration {
    encryption_type = "AES256"
  }
}

# Keep the newest 100 images (each release is one, tagged with its commit).
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the newest 100 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 100
      }
      action = { type = "expire" }
    }]
  })
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}
