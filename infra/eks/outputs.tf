output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.main.endpoint
}

output "kubeconfig_command" {
  description = "Run on your laptop (add --profile <your-profile>) and on Jenkins (as the jenkins user)"
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.main.name} --region ${var.aws_region}"
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "node_role_arn" {
  value = aws_iam_role.node.arn
}

output "api_access_cidrs" {
  description = "Addresses allowed to reach the Kubernetes API"
  value       = local.api_cidrs
}

output "lbc_role_arn" {
  description = "IAM role used by the AWS Load Balancer Controller through Pod Identity"
  value       = aws_iam_role.lbc.arn
}

output "node_group_asg_name" {
  description = "Auto Scaling group behind the managed node group (used by the Cluster Autoscaler)"
  value       = local.asg_name
}

output "log_group_name" {
  description = "CloudWatch log group the application logs are written to"
  value       = local.log_group_name
}
