#!/bin/bash
# Installs Terraform, Helm and kubectl on the Jenkins server, each verified against its published checksum.
# Run as root in an SSM shell:
#   sudo TF_VERSION=1.15.3 HELM_VERSION=v3.19.0 KUBECTL_MINOR=1.35 bash jenkins-install-tools.sh
# Use the versions you run on your laptop (terraform version, helm version --short). Re-run with the new KUBECTL_MINOR after an upgrade.
set -euo pipefail
: "${TF_VERSION:?set TF_VERSION}" "${HELM_VERSION:?set HELM_VERSION (with the leading v)}" "${KUBECTL_MINOR:?set KUBECTL_MINOR, e.g. 1.36}"
T="$(mktemp -d)"; cd "$T"

echo "== Terraform $TF_VERSION"
curl -fsSLO "https://releases.hashicorp.com/terraform/${TF_VERSION}/terraform_${TF_VERSION}_linux_amd64.zip"
curl -fsSLO "https://releases.hashicorp.com/terraform/${TF_VERSION}/terraform_${TF_VERSION}_SHA256SUMS"
grep " terraform_${TF_VERSION}_linux_amd64.zip\$" "terraform_${TF_VERSION}_SHA256SUMS" | sha256sum --check
unzip -qo "terraform_${TF_VERSION}_linux_amd64.zip" terraform && install -m 0755 terraform /usr/local/bin/terraform

echo "== Helm $HELM_VERSION"
curl -fsSLO "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz"
curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz.sha256sum" -o helm.sha256
sed -i "s#  .*#  helm-${HELM_VERSION}-linux-amd64.tar.gz#" helm.sha256 || true
sha256sum --check helm.sha256
tar -xzf "helm-${HELM_VERSION}-linux-amd64.tar.gz" && install -m 0755 linux-amd64/helm /usr/local/bin/helm

echo "== kubectl (latest patch of $KUBECTL_MINOR)"
KVER="$(curl -fsSL "https://dl.k8s.io/release/stable-${KUBECTL_MINOR}.txt")"
curl -fsSLo kubectl "https://dl.k8s.io/release/${KVER}/bin/linux/amd64/kubectl"
curl -fsSLo kubectl.sha256 "https://dl.k8s.io/release/${KVER}/bin/linux/amd64/kubectl.sha256"
echo "$(cat kubectl.sha256)  kubectl" | sha256sum --check
install -m 0755 kubectl /usr/local/bin/kubectl

echo; terraform version | head -1; helm version --short; kubectl version --client | head -1
rm -rf "$T"
