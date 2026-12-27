#!/usr/bin/env bash
# Evidence for the Phase 10 hardening: runs read-only checks (plus a few short-lived test pods that delete themselves)
# and prints PASS / FAIL for each. Run from Git Bash on your laptop with admin credentials:
#   export AWS_PROFILE=petclinic ; aws eks update-kubeconfig --name petclinic-eks --region ap-south-1 --profile petclinic
#   bash scripts/security-check.sh
# The Jenkins RBAC checks need the Jenkins server itself: see the commands printed at the end.
set -uo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER="petclinic-eks"
PASS=0; FAIL=0
ok()  { echo "PASS  $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $1"; FAIL=$((FAIL+1)); }
check()       { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
expect_fail() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }

CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in *petclinic-eks*) ;; *) echo "Refusing: kubectl context is '$CTX', not $CLUSTER."; exit 1 ;; esac

# short-lived pod that fetches a URL; it meets the "restricted" Pod Security level so it is admitted in any namespace
probe() {   # $1 namespace   $2 label (or "")   $3 url
  local name="sec-probe-$RANDOM"
  local overrides='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":10001,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"'"$name"'","image":"public.ecr.aws/docker/library/busybox:1.36","command":["wget","-q","-O","/dev/null","-T","4","'"$3"'"],"securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}'
  if [ -n "$2" ]; then
    kubectl -n "$1" run "$name" --rm -i --restart=Never --labels="$2" --image=public.ecr.aws/docker/library/busybox:1.36 --overrides="$overrides"
  else
    kubectl -n "$1" run "$name" --rm -i --restart=Never --image=public.ecr.aws/docker/library/busybox:1.36 --overrides="$overrides"
  fi
}

echo "== Kubernetes =="
psa="$(kubectl get ns petclinic -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' | tr -d '\r')"
[ "$psa" = "restricted" ] && ok "Pod Security 'restricted' is enforced on petclinic" || bad "Pod Security enforce level is '$psa'"
expect_fail "a privileged pod is rejected" kubectl -n petclinic run psa-test --image=public.ecr.aws/docker/library/busybox:1.36 --privileged --dry-run=server
n="$(kubectl -n petclinic get networkpolicy -o name | wc -l | tr -d ' \r')"
[ "$n" -ge 6 ] && ok "$n NetworkPolicies present" || bad "only $n NetworkPolicies"
uids="$(kubectl -n petclinic get pods -o jsonpath='{range .items[*]}{.spec.securityContext.runAsUser}{"\n"}{end}' | tr -d '\r' | sort -u)"
[ "$uids" = "10001" ] && ok "every pod runs as UID 10001" || bad "pods with other users: $uids"
echo "   (network tests start short-lived pods, about 15 seconds each)"
check       "allowed: a smoke-test labelled pod can reach vets-service" probe petclinic "app.kubernetes.io/name=smoke-test" "http://vets-service:8083/vets"
expect_fail "blocked: an unlabelled pod in petclinic cannot reach vets-service" probe petclinic "" "http://vets-service:8083/vets"
expect_fail "blocked: a pod in another namespace cannot reach vets-service" probe default "" "http://vets-service.petclinic:8083/vets"

echo "== AWS =="
repos="$(aws ecr describe-repositories --region "$REGION" --query "repositories[?starts_with(repositoryName,'petclinic/')].[imageTagMutability,imageScanningConfiguration.scanOnPush]" --output text 2>/dev/null | tr -d '\r')"
cnt="$(printf '%s\n' "$repos" | grep -c .)"
badrepos="$(printf '%s\n' "$repos" | grep -vc 'IMMUTABLE.*True')"
[ "$cnt" -ge 7 ] && [ "$badrepos" -eq 0 ] && ok "$cnt ECR repositories: immutable tags and scan on push" || bad "ECR repositories not all immutable with scan on push"
aws eks describe-cluster --name "$CLUSTER" --region "$REGION" --query "cluster.logging.clusterLogging[?enabled].types[]" --output text 2>/dev/null | grep -q audit \
  && ok "EKS audit logging is on" || bad "EKS audit logging is off"
aws eks describe-cluster --name "$CLUSTER" --region "$REGION" --query "cluster.resourcesVpcConfig.publicAccessCidrs" --output text 2>/dev/null | grep -q "0.0.0.0/0" \
  && bad "the Kubernetes API is open to the whole internet" || ok "the Kubernetes API is limited to specific addresses"
imds="$(aws ec2 describe-instances --region "$REGION" --filters "Name=tag:eks:cluster-name,Values=$CLUSTER" "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].MetadataOptions.[HttpTokens,HttpPutResponseHopLimit]" --output text 2>/dev/null | tr -d '\r')"
nodes="$(printf '%s\n' "$imds" | grep -c .)"; weak="$(printf '%s\n' "$imds" | grep -vc 'required.1')"
[ "$nodes" -ge 1 ] && [ "$weak" -eq 0 ] && ok "$nodes node(s): IMDSv2 required, hop limit 1" || bad "node metadata settings are weaker than IMDSv2 with hop limit 1"

echo "== Repository =="
if command -v trivy >/dev/null 2>&1; then
  check "no secrets in the working tree (trivy)" trivy fs -q --scanners secret --exit-code 1 --skip-dirs .git --skip-dirs infra/eks/.terraform --skip-dirs infra/bootstrap/.terraform --skip-dirs infra/dns/.terraform .
else
  echo "SKIP  trivy not installed on this machine"
fi

echo
echo "Result: $PASS passed, $FAIL failed"
cat << 'TXT'

Jenkins RBAC (run these in an SSM shell on the Jenkins server):
  sudo -u jenkins aws eks update-kubeconfig --name petclinic-eks --region ap-south-1
  sudo -u jenkins kubectl auth can-i patch deployments -n petclinic     # expect: yes
  sudo -u jenkins kubectl auth can-i create pods -n petclinic           # expect: yes
  sudo -u jenkins kubectl auth can-i get secrets -n petclinic           # expect: no
  sudo -u jenkins kubectl auth can-i get configmaps -n petclinic        # expect: no
  sudo -u jenkins kubectl auth can-i create deployments -n petclinic    # expect: no
  sudo -u jenkins kubectl auth can-i get pods -n kube-system            # expect: no
TXT
[ "$FAIL" -eq 0 ]
