provider "aws" {
  region = var.region
}

terraform {
  backend "s3" {
    bucket         = "kubernetes-helm-state-230150030147"
    key            = "eks/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "kubernetes-helm"
  }
}

## Network layer vpc

resource "aws_vpc" "vpc_eks" {
  cidr_block = var.vpc_cidr
  tags = {
    Name = "main"
  }
}

resource "aws_internet_gateway" "internet_gateway_eks" {
  vpc_id = aws_vpc.vpc_eks.id
}

resource "aws_subnet" "public_subnet_eks_1" {
  vpc_id            = aws_vpc.vpc_eks.id
  cidr_block        = "10.0.1.0/24"
  availability_zone = var.vpc_azs[0]
  map_public_ip_on_launch = true

  tags = {
    Name                                = "eks-subnet-0"
    "kubernetes.io/cluster/eks-cluster" = "shared"
    "kubernetes.io/role/elb"            = "1"
  }
}

resource "aws_subnet" "public_subnet_eks_2" {
  vpc_id            = aws_vpc.vpc_eks.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = var.vpc_azs[1]
  map_public_ip_on_launch = true

  tags = {
    Name                                = "eks-subnet-1"
    "kubernetes.io/cluster/eks-cluster" = "shared"
    "kubernetes.io/role/elb"            = "1"
  }
}



resource "aws_route_table" "public_route_table_eks" {
  vpc_id = aws_vpc.vpc_eks.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.internet_gateway_eks.id
  }

  tags = {
    Name = "eks-public-rt"
  }
}


resource "aws_route_table_association" "public_route_table_association_eks" {
  subnet_id       = aws_subnet.public_subnet_eks_1.id
  route_table_id  = aws_route_table.public_route_table_eks.id
}
resource "aws_route_table_association" "public_route_table_association_eks_2" {
  subnet_id       = aws_subnet.public_subnet_eks_2.id
  route_table_id  = aws_route_table.public_route_table_eks.id
}


## AWS EKS Terraform module.

# fetch available availabiltiy zones (if your var.vpc_azs isn't fully defined)

data "aws_availability_zones" "available" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

module "eks" {
    source = "terraform-aws-modules/eks/aws"
    version = "~> 20.0"

    cluster_name = "eks-cluster"
    cluster_version = "1.30"

    # allow your local machine to connect to the cluster
    cluster_endpoint_public_access = true

    vpc_id = aws_vpc.vpc_eks.id
    subnet_ids = [aws_subnet.public_subnet_eks_1.id, aws_subnet.public_subnet_eks_2.id]

    eks_managed_node_groups = {
        lab_nodes = {
            min_size = 1
            max_size = 2
            desired_size = 1
            instance_types = ["t3.medium"]
        }
    }

    # Grants the IAM user running terraform admin access to the cluster
    enable_cluster_creator_admin_permissions = true
}

# Configure the kubernetes and helm providers to talk to your new cluster
# Configure the kubernetes and helm providers (Legacy v1.x Syntax)
provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name]
      command     = "aws"
    }
  }
}

# Deploy a basic helm chart (Legacy v1.x Syntax)
resource "helm_release" "nginx" {
  name       = "nginx"
  chart      = "nginx"
  repository = "https://charts.bitnami.com/bitnami"
  namespace  = "default"
  timeout    = 600
  atomic          = true
  cleanup_on_fail = true

  # Legacy syntax uses a list of objects assigned with an equals sign
  set = [
    {
      name  = "replicaCount"
      value = "2"
    },
    {
      name  = "service.type"
      value = "LoadBalancer"
    }
  ]

  depends_on = [module.eks]
}

# ==========================================
## CI/CD & GitOps
# ==========================================

# Deploy ArgoCD into the cluster
resource "helm_release" "argocd" {
  name             = "argo-cd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  namespace        = "argocd"
  create_namespace = true
  timeout          = 600

  # We will use port-forwarding to access the UI to save you AWS LoadBalancer costs
  depends_on = [module.eks]
}


# ==========================================
# Phase 4: CI/CD - Container Registry (ECR)
# ==========================================

resource "aws_ecr_repository" "app_repo" {
  name                 = "platform-app-repo"
  
  # Senior Best Practice: Prevent overwriting existing image tags
  image_tag_mutability = "IMMUTABLE" 

  # Senior Best Practice: Automatically scan containers for vulnerabilities
  image_scanning_configuration {
    scan_on_push = true 
  }
}

# Output the URL so you can use it in your CI pipeline later
output "ecr_repository_url" {
  value = aws_ecr_repository.app_repo.repository_url
}