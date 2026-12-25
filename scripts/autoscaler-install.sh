#!/usr/bin/env bash
# Installs the Cluster Autoscaler with Helm (once per cluster, after terraform apply in infra/eks).
# Chart 9.60.0 ships Cluster Autoscaler 1.35.0, which matches Kubernetes 1.35. The newer charts (9.60.1, 9.61.0) ship 1.37.0:
# do not use them on a 1.35 cluster. When you upgrade Kubernetes, upgrade this pin too.
# Usage: bash scripts/autoscaler-install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REGION="${AWS_REGION:-ap-south-1}"
CHART_VERSION="9.60.0"
IMAGE_TAG="v1.35.0"

CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in
  *petclinic-eks*) ;;
  *) echo "Refusing: kubectl context is '$CTX', not petclinic-eks."; exit 1 ;;
esac

ASG="$(terraform -chdir=infra/eks output -raw node_group_asg_name | tr -d '\r')"
echo "Node group Auto Scaling group: $ASG   Chart: $CHART_VERSION   Image: $IMAGE_TAG"

helm repo add autoscaler https://kubernetes.github.io/autoscaler >/dev/null 2>&1 || true
helm repo update autoscaler

# scale-down timings are shortened (5m instead of 10m) so the lab test finishes quickly
helm upgrade --install cluster-autoscaler autoscaler/cluster-autoscaler \
  --namespace kube-system \
  --version "$CHART_VERSION" \
  --set fullnameOverride=cluster-autoscaler \
  --set cloudProvider=aws \
  --set awsRegion="$REGION" \
  --set 'autoscalingGroups[0].name='"$ASG" \
  --set 'autoscalingGroups[0].minSize=1' \
  --set 'autoscalingGroups[0].maxSize=3' \
  --set rbac.serviceAccount.create=true \
  --set rbac.serviceAccount.name=cluster-autoscaler \
  --set image.tag="$IMAGE_TAG" \
  --set replicaCount=1 \
  --set resources.requests.cpu=50m \
  --set resources.requests.memory=128Mi \
  --set resources.limits.memory=256Mi \
  --set extraArgs.skip-nodes-with-system-pods=false \
  --set extraArgs.scale-down-unneeded-time=5m \
  --set extraArgs.scale-down-delay-after-add=5m \
  --wait --timeout 5m

kubectl -n kube-system rollout status deployment/cluster-autoscaler --timeout=180s
kubectl -n kube-system logs deploy/cluster-autoscaler --tail=10 || true
echo "Autoscaler ready. Watch it with: kubectl -n kube-system logs -f deploy/cluster-autoscaler"
