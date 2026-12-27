data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "${var.cluster_name}-node"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
}

resource "aws_iam_role_policy_attachment" "node_worker" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "node_cni" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

# Image pulls, least privilege: this project's repositories plus the AWS-owned registry that hosts the EKS add-on images
# (vpc-cni, kube-proxy, coredns, pod-identity-agent) for this region. The earlier mistake was allowing ONLY the first one,
# which left the nodes unable to start their own add-ons. If a fresh cluster ever shows NotReady nodes with ImagePullBackOff
# on kube-system pods, set node_ecr_full_read = true (terraform.tfvars) to go back to the broad AWS-managed read policy.
data "aws_iam_policy_document" "node_ecr" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "EcrPull"
    actions = [
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchCheckLayerAvailability",
    ]
    resources = [
      "arn:aws:ecr:${var.aws_region}:${data.aws_caller_identity.current.account_id}:repository/${var.project}/*",
      "arn:aws:ecr:${var.aws_region}:${var.eks_addon_registry_account}:repository/*",
    ]
  }
}

resource "aws_iam_role_policy" "node_ecr" {
  name   = "ecr-pull-scoped"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node_ecr.json
}

resource "aws_iam_role_policy_attachment" "node_ecr_readonly" {
  count      = var.node_ecr_full_read ? 1 : 0
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# Launch template: IMDSv2 only, and a hop limit of 1 so pods cannot reach the instance metadata service and steal the node
# role's credentials. (The controllers get region and VPC id explicitly and use Pod Identity, so none of them needs it.)
resource "aws_launch_template" "node" {
  name_prefix = "${var.cluster_name}-node-"

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.node_disk_gb
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.cluster_name}-node"
    }
  }
}

resource "aws_eks_node_group" "main" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "${var.cluster_name}-default"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = aws_subnet.public[*].id

  ami_type       = "AL2023_x86_64_STANDARD"
  capacity_type  = var.node_capacity_type
  instance_types = var.node_instance_types

  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }

  scaling_config {
    min_size     = var.node_min
    desired_size = var.node_desired
    max_size     = var.node_max
  }

  update_config {
    max_unavailable = 1
  }

  labels = {
    workload = var.project
  }

  # Phase 8 (autoscaling) changes the desired size; do not let Terraform fight it
  lifecycle {
    ignore_changes = [scaling_config[0].desired_size]
  }

  depends_on = [
    aws_iam_role_policy_attachment.node_worker,
    aws_iam_role_policy_attachment.node_cni,
    aws_iam_role_policy.node_ecr,
  ]
}

# Managed add-ons. EKS installs vpc-cni, kube-proxy and CoreDNS itself at cluster creation;
# OVERWRITE lets Terraform adopt them. eks-pod-identity-agent is used by the Load Balancer Controller (Phase 6) and the
# Cluster Autoscaler (Phase 8). metrics-server (a community add-on, no IAM needed) feeds "kubectl top" and the HPAs.
locals {
  addons = ["vpc-cni", "kube-proxy", "coredns", "eks-pod-identity-agent", "metrics-server"]
}

resource "aws_eks_addon" "this" {
  for_each                    = toset(local.addons)
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = each.key
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  # vpc-cni enforces Kubernetes NetworkPolicies natively once this is on (k8s/network-policies.yaml)
  configuration_values = each.key == "vpc-cni" ? jsonencode({ enableNetworkPolicy = "true" }) : null

  depends_on = [aws_eks_node_group.main]
}
