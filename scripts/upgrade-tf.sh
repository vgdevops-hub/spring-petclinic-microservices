#!/bin/bash
# Terraform wrapper for the upgrade pipeline. Environment: BACKEND_HCL, EKS_TFVARS (secret files), TF_EXTRA_VARS (-var ...).
#   plan   -> infra/eks/tfplan, plan.txt (readable) and plan.json (for the guard)
#   apply  -> applies exactly the saved tfplan
#   output <name>
set -euo pipefail
cd "$(dirname "$0")/../infra/eks"
CMD="${1:?usage: upgrade-tf.sh plan|apply|output <name>}"
terraform init -input=false -backend-config="$BACKEND_HCL" >/dev/null
case "$CMD" in
  plan)
    # shellcheck disable=SC2086
    terraform plan -input=false -lock-timeout=5m -var-file="$EKS_TFVARS" ${TF_EXTRA_VARS:-} -out=tfplan
    terraform show -no-color tfplan > plan.txt
    terraform show -json tfplan > plan.json
    ;;
  apply)  terraform apply -input=false -lock-timeout=5m tfplan ;;
  output) terraform output -raw "${2:?output name}" ;;
  *) echo "unknown command $CMD" >&2; exit 1 ;;
esac
