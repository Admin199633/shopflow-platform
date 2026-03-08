# terraform/main.tf  – Root module
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }

  # Remote state – uncomment for team use
  # backend "s3" {
  #   bucket         = "shopflow-tfstate"
  #   key            = "prod/terraform.tfstate"
  #   region         = "us-east-1"
  #   encrypt        = true
  #   dynamodb_table = "shopflow-tflock"
  # }
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project     = "shopflow"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

variable "aws_region"   { default = "us-east-1" }
variable "environment"  { default = "prod" }

module "vpc" {
  source      = "./vpc"
  environment = var.environment
  vpc_cidr    = "10.0.0.0/16"
  az_count    = 2
}

module "security" {
  source      = "./security"
  environment = var.environment
  vpc_id      = module.vpc.vpc_id
}

module "eks" {
  source          = "./eks"
  environment     = var.environment
  cluster_version = "1.29"
  vpc_id          = module.vpc.vpc_id
  private_subnets = module.vpc.private_subnets
}

output "cluster_name"     { value = module.eks.cluster_name }
output "cluster_endpoint" { value = module.eks.cluster_endpoint }
