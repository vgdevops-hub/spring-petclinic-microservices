#!/usr/bin/env bash
# Installs Fluent Bit, which ships the petclinic container logs to the CloudWatch log group.
# Needs: infra/bootstrap applied (log group) and infra/eks applied (Pod Identity role), helm, kubectl on petclinic-eks.
# Usage: bash scripts/logging-install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REGION="${AWS_REGION:-ap-south-1}"
CHART_VERSION="0.2.1"   # AWS for Fluent Bit 3.2.1

CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in
  *petclinic-eks*) ;;
  *) echo "Refusing: kubectl context is '$CTX', not petclinic-eks."; exit 1 ;;
esac

LOG_GROUP="$(terraform -chdir=infra/bootstrap output -raw log_group_name | tr -d '\r')"
echo "Log group: $LOG_GROUP   Region: $REGION   Chart: $CHART_VERSION"

helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks

helm upgrade --install aws-for-fluent-bit eks/aws-for-fluent-bit \
  --namespace logging --create-namespace \
  --version "$CHART_VERSION" \
  -f monitoring/fluent-bit-values.yaml \
  --set cloudWatchLogs.logGroupName="$LOG_GROUP" \
  --set cloudWatchLogs.region="$REGION" \
  --wait --timeout 5m

kubectl -n logging get pods -o wide
echo "Check CloudWatch > Log groups > $LOG_GROUP, or: kubectl -n logging logs -l app.kubernetes.io/name=aws-for-fluent-bit --tail=20"
