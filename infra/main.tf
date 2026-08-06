terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

provider "aws" {
  region = var.region
}

variable "region" {
  default = "us-west-2"
}

# ── Container registry ─────────────────────────────────────────
resource "aws_ecr_repository" "hello" {
  name         = "hello-ecr"
  force_delete = true # lets `terraform destroy` remove it even with images
}

# ── Network (VPC the EKS cluster lives in) ─────────────────────
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.0"

  name = "demo-vpc"
  cidr = "10.0.0.0/16"

  azs             = ["${var.region}a", "${var.region}b"]
  private_subnets = ["10.0.1.0/24", "10.0.2.0/24"]
  public_subnets  = ["10.0.101.0/24", "10.0.102.0/24"]

  enable_nat_gateway = true
  single_nat_gateway = true # 1 NAT to keep lab cost down

  # Tags EKS needs to auto-discover subnets for load balancers
  public_subnet_tags  = { "kubernetes.io/role/elb" = 1 }
  private_subnet_tags = { "kubernetes.io/role/internal-elb" = 1 }
}

# ── EKS cluster + managed node group ───────────────────────────
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.0"

  cluster_name    = "demo-eks"
  cluster_version = "1.30"

  cluster_endpoint_public_access = true

  # Give the identity running terraform admin access in the cluster,
  # so `kubectl` works right after apply.
  enable_cluster_creator_admin_permissions = true

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  eks_managed_node_groups = {
    default = {
      instance_types = ["t3.medium"]
      min_size       = 2
      max_size       = 3
      desired_size   = 2
    }
  }
}

output "ecr_url" {
  value = aws_ecr_repository.hello.repository_url
}

output "cluster_name" {
  value = module.eks.cluster_name
}
