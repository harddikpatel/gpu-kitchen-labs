# EKS stack for labs 03 to 07: a small cluster with one system node, and Karpenter for the GPU nodes.
# Network is public subnets only, with no NAT gateway: nodes get a public IP and reach ECR,
# Hugging Face and S3 directly. Security groups allow no inbound traffic from the internet.
#
# Run verify-clean.sh --pre-destroy before `terraform destroy`: Karpenter nodes are not in this state.

data "aws_caller_identity" "current" {}

locals {
  name = var.cluster_name
}

################################################################################
# Network: public subnets only, no NAT gateway
################################################################################

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.9.0"

  name = local.name
  cidr = var.vpc_cidr
  azs  = var.azs

  public_subnets          = [for i, az in var.azs : cidrsubnet(var.vpc_cidr, 4, i)]
  map_public_ip_on_launch = true

  enable_nat_gateway = false

  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
    # Karpenter launches GPU nodes into the subnets with this tag
    "karpenter.sh/discovery" = local.name
  }
}

################################################################################
# EKS cluster and the system node group
################################################################################

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.31.0"

  name               = local.name
  kubernetes_version = var.kubernetes_version

  # API endpoint is public, but only your IP can reach it
  endpoint_public_access       = true
  endpoint_public_access_cidrs = [var.my_ip_cidr]

  # Gives the identity that runs Terraform admin access, so install.sh can deploy Karpenter
  enable_cluster_creator_admin_permissions = true

  # Lab cost guards: no control plane logs, no customer KMS key (EKS still encrypts
  # secrets with an AWS owned key), no IRSA OIDC provider (Pod Identity is used instead)
  enabled_log_types           = []
  create_cloudwatch_log_group = false
  encryption_config           = null
  create_kms_key              = false
  enable_irsa                 = false

  addons = {
    coredns = {}
    eks-pod-identity-agent = {
      before_compute = true
    }
    kube-proxy = {}
    vpc-cni = {
      before_compute = true
    }
  }

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnets

  # One small node for Karpenter, CoreDNS and the add-ons. GPU nodes come from Karpenter.
  eks_managed_node_groups = {
    system = {
      ami_type       = "AL2023_x86_64_STANDARD"
      instance_types = ["t3.medium"]

      min_size     = 1
      max_size     = 1
      desired_size = 1

      labels = {
        # Karpenter runs on this node, never on a node it manages itself
        "karpenter.sh/controller" = "true"
      }
    }
  }

  node_security_group_tags = {
    # Karpenter attaches this security group to the GPU nodes.
    # Only one security group per cluster may carry this tag.
    "karpenter.sh/discovery" = local.name
  }
}

################################################################################
# Karpenter: controller role (Pod Identity), node role, interruption queue
################################################################################

module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "21.31.0"

  cluster_name = module.eks.cluster_name

  # Fixed name, because ec2nodeclass.yaml refers to it
  node_iam_role_use_name_prefix   = false
  node_iam_role_name              = "${local.name}-karpenter-node"
  create_pod_identity_association = true

  # SSM shell on the GPU nodes, for nvidia-smi and debugging. No SSH, no key pair.
  node_iam_role_additional_policies = {
    AmazonSSMManagedInstanceCore = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }
}

################################################################################
# S3 bucket for model weights (Run:ai Model Streamer test)
################################################################################

resource "aws_s3_bucket" "models" {
  bucket_prefix = "${local.name}-models-"
  # Lab bucket: destroy removes it with the weights in it
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "models" {
  bucket                  = aws_s3_bucket.models.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "models" {
  bucket = aws_s3_bucket.models.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Pod Identity roles: vllm can only read the bucket; model-loader can also write to it.
data "aws_iam_policy_document" "pod_identity_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "models_read" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.models.arn]
  }
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.models.arn}/*"]
  }
}

data "aws_iam_policy_document" "models_write" {
  source_policy_documents = [data.aws_iam_policy_document.models_read.json]
  statement {
    actions   = ["s3:PutObject", "s3:AbortMultipartUpload"]
    resources = ["${aws_s3_bucket.models.arn}/*"]
  }
}

locals {
  pod_roles = {
    vllm         = data.aws_iam_policy_document.models_read.json
    model-loader = data.aws_iam_policy_document.models_write.json
  }
}

resource "aws_iam_role" "pod" {
  for_each           = local.pod_roles
  name               = "${local.name}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
}

resource "aws_iam_role_policy" "pod" {
  for_each = local.pod_roles
  name     = "models-bucket"
  role     = aws_iam_role.pod[each.key].id
  policy   = each.value
}

resource "aws_eks_pod_identity_association" "pod" {
  for_each        = local.pod_roles
  cluster_name    = module.eks.cluster_name
  namespace       = var.lab_namespace
  service_account = each.key
  role_arn        = aws_iam_role.pod[each.key].arn
}
