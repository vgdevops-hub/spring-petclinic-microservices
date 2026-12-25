# Cluster Autoscaler (Phase 8): adds/removes worker nodes by changing the node group's Auto Scaling group size.
# IAM comes from EKS Pod Identity. The service account "cluster-autoscaler" (kube-system) is created by the Helm chart
# (scripts/autoscaler-install.sh). The scale actions are limited to THIS node group's Auto Scaling group.
locals {
  asg_name = aws_eks_node_group.main.resources[0].autoscaling_groups[0].name
}

data "aws_iam_policy_document" "ca" {
  statement {
    sid = "Discover"
    actions = [
      "autoscaling:DescribeAutoScalingGroups",
      "autoscaling:DescribeAutoScalingInstances",
      "autoscaling:DescribeLaunchConfigurations",
      "autoscaling:DescribeScalingActivities",
      "autoscaling:DescribeTags",
      "ec2:DescribeImages",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeLaunchTemplateVersions",
      "ec2:GetInstanceTypesFromInstanceRequirements",
      "eks:DescribeNodegroup",
    ]
    resources = ["*"] # read-only describe calls do not support resource-level scoping
  }

  statement {
    sid       = "ScaleOnlyThisNodeGroup"
    actions   = ["autoscaling:SetDesiredCapacity", "autoscaling:TerminateInstanceInAutoScalingGroup"]
    resources = ["arn:aws:autoscaling:${var.aws_region}:${data.aws_caller_identity.current.account_id}:autoScalingGroup:*:autoScalingGroupName/${local.asg_name}"]
  }
}

resource "aws_iam_role" "ca" {
  name               = "${var.cluster_name}-cluster-autoscaler"
  assume_role_policy = data.aws_iam_policy_document.lbc_assume.json # same Pod Identity trust policy as the load balancer controller
}

resource "aws_iam_role_policy" "ca" {
  name   = "cluster-autoscaler"
  role   = aws_iam_role.ca.id
  policy = data.aws_iam_policy_document.ca.json
}

resource "aws_eks_pod_identity_association" "ca" {
  cluster_name    = aws_eks_cluster.main.name
  namespace       = "kube-system"
  service_account = "cluster-autoscaler"
  role_arn        = aws_iam_role.ca.arn

  depends_on = [aws_eks_addon.this]
}
