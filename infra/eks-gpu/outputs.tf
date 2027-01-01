output "cluster_name" {
  value = module.eks.cluster_name
}

output "kubeconfig" {
  description = "Adds the cluster to your kubeconfig, with the context name that verify-clean.sh expects."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name} --alias ${module.eks.cluster_name}"
}

output "install_env" {
  description = "Paste into your shell before ../../labs/lab-03-eks-karpenter/install.sh"
  value       = <<-EOT
    export CLUSTER_NAME=${module.eks.cluster_name}
    export CLUSTER_ENDPOINT=${module.eks.cluster_endpoint}
    export KARPENTER_QUEUE=${module.karpenter.queue_name}
    export KARPENTER_NODE_ROLE=${module.karpenter.node_iam_role_name}
    export MODELS_BUCKET=${aws_s3_bucket.models.id}
  EOT
}
