#!/usr/bin/env bash
# Installs Prometheus + Grafana (kube-prometheus-stack) and the Petclinic scrape config, alerts and dashboard.
# Run after the services are deployed. Needs: helm, kubectl on petclinic-eks, AWS_PROFILE exported.
# Usage: bash scripts/monitoring-install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

CHART_VERSION="94.6.0"   # the chart ships new versions almost daily, including breaking major versions: pin and upgrade deliberately

CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in
  *petclinic-eks*) ;;
  *) echo "Refusing: kubectl context is '$CTX', not petclinic-eks."; exit 1 ;;
esac

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update prometheus-community

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -

# Grafana admin login: random password stored only in a Kubernetes Secret, shown once, never written to Git
if ! kubectl -n monitoring get secret grafana-admin >/dev/null 2>&1; then
  PASS="$(head -c 24 /dev/urandom | base64 | tr -d '\r\n/+=' | cut -c1-20)"
  kubectl -n monitoring create secret generic grafana-admin \
    --from-literal=admin-user=admin --from-literal=admin-password="$PASS"
  echo "=================================================="
  echo "Grafana login:  admin / $PASS      (shown once, save it now)"
  echo "=================================================="
fi

helm upgrade --install kps prometheus-community/kube-prometheus-stack \
  --namespace monitoring --version "$CHART_VERSION" \
  -f monitoring/kube-prometheus-stack-values.yaml \
  --wait --timeout 10m

kubectl apply -f monitoring/petclinic-servicemonitor.yaml -f monitoring/petclinic-alerts.yaml -f monitoring/petclinic-dashboard.yaml
kubectl -n monitoring get pods
echo
echo "Grafana    : kubectl -n monitoring port-forward svc/kps-grafana 3000:80       -> http://localhost:3000"
echo "Prometheus : kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090  -> http://localhost:9090/targets"
