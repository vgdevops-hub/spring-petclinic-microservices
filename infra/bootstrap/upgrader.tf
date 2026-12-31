# Cluster-upgrade automation (Jenkins pipeline jenkins/eks-upgrade/Jenkinsfile).
# The pipeline does NOT run with the Jenkins server's everyday role. It assumes this separate role for the length of a
# change, with short-lived credentials, and the role can only do what an upgrade needs.
locals {
  tfstate_bucket = "petclinic-tfstate-${data.aws_caller_identity.current.account_id}-${var.aws_region}" # same name as scripts/create-tfstate-bucket.sh
  cluster_arn    = "arn:aws:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:cluster/${var.eks_cluster_name}"
}

# The change freeze flag: service pipelines skip their deploy stage while it is "true"; the upgrade pipeline sets it.
resource "aws_ssm_parameter" "change_freeze" {
  name  = "/${var.project}/change-freeze"
  type  = "String"
  value = "false"

  lifecycle {
    ignore_changes = [value] # the pipelines change it, not Terraform
  }
}

data "aws_iam_policy_document" "upgrader_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.jenkins.arn]
    }
  }
}

resource "aws_iam_role" "upgrader" {
  name                 = "${var.project}-eks-upgrader"
  assume_role_policy   = data.aws_iam_policy_document.upgrader_trust.json
  max_session_duration = 3600 # role chaining from the instance role is limited to one hour; the pipeline re-assumes per step
}

data "aws_iam_policy_document" "upgrader" {
  # Terraform state of the EKS stack (read the bootstrap state for its outputs, write the EKS state and its lock file)
  statement {
    sid       = "StateBucketList"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.tfstate_bucket}"]
  }
  statement {
    sid       = "StateRead"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${local.tfstate_bucket}/eks/*", "arn:aws:s3:::${local.tfstate_bucket}/bootstrap/*"]
  }
  statement {
    sid       = "StateWriteEksOnly"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["arn:aws:s3:::${local.tfstate_bucket}/eks/*"]
  }

  # Read-only access so "terraform plan" can refresh every resource of the EKS stack
  statement {
    sid = "ReadForTerraformRefresh"
    actions = [
      "eks:Describe*", "eks:List*",
      "ec2:Describe*",
      "autoscaling:Describe*",
      "iam:Get*", "iam:List*",
      "ecr:DescribeRepositories",
      "sts:GetCallerIdentity",
    ]
    resources = ["*"]
  }

  # The ONLY changes this role may make: raise the versions of this cluster, its node group and its add-ons
  statement {
    sid     = "UpgradeThisCluster"
    actions = ["eks:UpdateClusterVersion", "eks:UpdateNodegroupVersion", "eks:UpdateNodegroupConfig", "eks:UpdateAddon", "eks:UpdateClusterConfig", "eks:TagResource", "eks:UntagResource"]
    resources = [
      local.cluster_arn,
      "arn:aws:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:nodegroup/${var.eks_cluster_name}/*/*",
      "arn:aws:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:addon/${var.eks_cluster_name}/*/*",
    ]
  }

  statement {
    sid       = "ChangeFreezeFlag"
    actions   = ["ssm:GetParameter", "ssm:PutParameter"]
    resources = [aws_ssm_parameter.change_freeze.arn]
  }
}

resource "aws_iam_role_policy" "upgrader" {
  name   = "eks-upgrade"
  role   = aws_iam_role.upgrader.id
  policy = data.aws_iam_policy_document.upgrader.json
}
