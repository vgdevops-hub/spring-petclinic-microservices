#!/usr/bin/env bash
# First/manual deployment of all seven services to the EKS cluster, using the newest image Jenkins pushed to ECR.
# Run from Git Bash after:  export AWS_PROFILE=petclinic
#                           aws eks update-kubeconfig --name petclinic-eks --region ap-south-1 --profile petclinic
# Usage: bash scripts/k8s-deploy.sh
# After this, Jenkins (Phase 7) updates individual Deployments with "kubectl set image".
set -euo pipefail
cd "$(dirname "$0")/.."          # relative paths only: kubectl.exe does not understand Git Bash paths

REGION="${AWS_REGION:-ap-south-1}"
SERVICES=(config-server discovery-server api-gateway customers-service visits-service vets-service admin-server)

# Safety: never apply to a local cluster (Docker Desktop, kind, minikube...)
CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in
  *petclinic-eks*) ;;
  *) echo "Refusing to continue: kubectl context is '$CTX', not the petclinic-eks cluster."
     echo "Run: aws eks update-kubeconfig --name petclinic-eks --region $REGION --profile petclinic"; exit 1 ;;
esac

if grep -q "<your-github-username>" k8s/01-config.yaml; then
  echo "Edit k8s/01-config.yaml first: put your GitHub username in SPRING_CLOUD_CONFIG_SERVER_GIT_URI."; exit 1
fi

ACCOUNT="$(aws sts get-caller-identity --query Account --output text | tr -d '\r')"
REGISTRY="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"
echo "Registry: ${REGISTRY}"
echo "Newest image tag per service:"

SED_ARGS=()
for s in "${SERVICES[@]}"; do
  tag="$(aws ecr describe-images --repository-name "petclinic/${s}" --region "${REGION}" \
          --query 'sort_by(imageDetails[?imageTags!=null],&imagePushedAt)[-1].imageTags[0]' --output text | tr -d '\r')"
  if [ -z "${tag}" ] || [ "${tag}" = "None" ]; then
    echo "No image found in ECR for petclinic/${s}. Run its Jenkins job (Build Now on main) first."; exit 1
  fi
  echo "  ${s} -> ${tag}"
  SED_ARGS+=(-e "s|image: __REGISTRY__/petclinic/${s}:__TAG__|image: ${REGISTRY}/petclinic/${s}:${tag}|")
done

MANIFEST="$(kubectl kustomize k8s | sed "${SED_ARGS[@]}")"
if printf '%s' "${MANIFEST}" | grep -q "__REGISTRY__\|__TAG__"; then
  echo "Unresolved image placeholder in the rendered manifest. Run: bash scripts/gen-k8s.sh"; exit 1
fi

printf '%s\n' "${MANIFEST}" | kubectl apply -f -

echo "Waiting for rollouts in dependency order..."
for s in "${SERVICES[@]}"; do
  kubectl -n petclinic rollout status "deployment/${s}" --timeout=600s
done
kubectl -n petclinic get pods -o wide
echo
echo "Try it:  kubectl -n petclinic port-forward svc/api-gateway 8080:8080     then browse http://localhost:8080"
echo "Eureka:  kubectl -n petclinic port-forward svc/discovery-server 8761:8761  then browse http://localhost:8761"
