# Central application log group (Phase 9). It lives in this long-lived stack so the logs SURVIVE the cluster
# being destroyed after every session. Fluent Bit in the cluster writes to it; retention keeps the cost small.
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.project}/${var.eks_cluster_name}/application"
  retention_in_days = var.log_retention_days
}

# EKS control-plane logs (audit, authenticator). Created here, before the cluster, so the retention applies and the audit
# trail survives the cluster being destroyed after each session.
resource "aws_cloudwatch_log_group" "eks_control_plane" {
  name              = "/aws/eks/${var.eks_cluster_name}/cluster"
  retention_in_days = var.log_retention_days
}
