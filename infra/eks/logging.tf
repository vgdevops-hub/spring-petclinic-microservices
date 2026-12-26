# Fluent Bit (Phase 9) ships container logs to the CloudWatch log group created in the bootstrap stack.
# IAM comes from EKS Pod Identity. The service account "aws-for-fluent-bit" (namespace logging) is created by the Helm chart
# (scripts/logging-install.sh). Apply the bootstrap stack first: this file reads its log_group_name output.
locals {
  log_group_name = data.terraform_remote_state.bootstrap.outputs.log_group_name
}

data "aws_iam_policy_document" "fluentbit" {
  statement {
    sid       = "WriteToTheApplicationLogGroupOnly"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = ["arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:log-group:${local.log_group_name}:*"]
  }
}

resource "aws_iam_role" "fluentbit" {
  name               = "${var.cluster_name}-fluent-bit"
  assume_role_policy = data.aws_iam_policy_document.lbc_assume.json # same Pod Identity trust policy as the other controllers
}

resource "aws_iam_role_policy" "fluentbit" {
  name   = "cloudwatch-logs-write"
  role   = aws_iam_role.fluentbit.id
  policy = data.aws_iam_policy_document.fluentbit.json
}

resource "aws_eks_pod_identity_association" "fluentbit" {
  cluster_name    = aws_eks_cluster.main.name
  namespace       = "logging"
  service_account = "aws-for-fluent-bit"
  role_arn        = aws_iam_role.fluentbit.arn

  depends_on = [aws_eks_addon.this]
}
