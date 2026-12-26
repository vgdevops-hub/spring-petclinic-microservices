# Central application log group (Phase 9). It lives in this long-lived stack so the logs SURVIVE the cluster
# being destroyed after every session. Fluent Bit in the cluster writes to it; retention keeps the cost small.
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.project}/${var.eks_cluster_name}/application"
  retention_in_days = var.log_retention_days
}
