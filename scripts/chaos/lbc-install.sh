#!/usr/bin/env bash
# Installs the AWS Load Balancer Controller with Helm (once per cluster, after terraform apply in infra/eks).
# Needs: helm (winget install Helm.Helm), kubectl pointed at petclinic-eks, AWS_PROFILE exported.
# Usage: bash scripts/lbc-install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER="petclinic-eks"
# AWS's EKS guide uses 3.6.3. 3.7.0 is newer but needs an extra IAM permission and CRD updates, so we pin the older release.
LBC_VERSION="3.6.3"

CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in
  *petclinic-eks*) ;;
  *) echo "Refusing: kubectl context is '$CTX'. Run: aws eks update-kubeconfig --name $CLUSTER --region $REGION --profile petclinic"; exit 1 ;;
esac

VPC_ID="$(terraform -chdir=infra/eks output -raw vpc_id | tr -d '\r')"
echo "Cluster: $CLUSTER  VPC: $VPC_ID  Controller/chart: $LBC_VERSION"

helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks

# region and vpcId are set explicitly because pods cannot read them from the instance metadata service
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --version "$LBC_VERSION" \
  --set clusterName="$CLUSTER" \
  --set region="$REGION" \
  --set vpcId="$VPC_ID" \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set replicaCount=1 \
  --set resources.requests.cpu=50m \
  --set resources.requests.memory=128Mi \
  --set resources.limits.memory=256Mi \
  --wait --timeout 5m

kubectl -n kube-system rollout status deployment/aws-load-balancer-controller --timeout=180s
kubectl get ingressclass
echo "Controller ready. Next: bash scripts/k8s-ingress.sh up"
