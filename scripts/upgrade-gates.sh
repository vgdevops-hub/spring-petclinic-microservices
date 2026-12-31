#!/bin/bash
# Go/no-go gates before an upgrade. Usage: upgrade-gates.sh <old-version> <target-version>
# Needs AWS credentials (the pipeline provides the upgrader role). Set RESUMING=1 when continuing a half-finished upgrade.
set -uo pipefail
cd "$(dirname "$0")/.."
OLD="${1:?old version}"; TARGET="${2:?target version}"
REGION="${AWS_REGION:-ap-south-1}"; CLUSTER="${CLUSTER:-petclinic-eks}"
FAIL=0
ok()   { echo "PASS  $1"; }
bad()  { echo "FAIL  $1"; FAIL=$((FAIL+1)); }
info() { echo "INFO  $1"; }
aw()   { aws "$@" --region "$REGION" 2>/dev/null | tr -d '\r'; }

# 1. exactly one minor version
[ "${OLD%%.*}" = "${TARGET%%.*}" ] && [ $(( ${TARGET#*.} - ${OLD#*.} )) -eq 1 ] \
  && ok "$OLD -> $TARGET is a single minor-version step" || bad "$OLD -> $TARGET is not a single minor step (EKS upgrades one minor at a time)"

# 2. the version was committed and reviewed in Git
read -r G1 G2 G3 < <(python3 -c "import json;d=json.load(open('infra/eks/upgrade.auto.tfvars.json'));print(d['kubernetes_version'],d['addons_kubernetes_version'],d['node_kubernetes_version'])")
[ "$G1" = "$TARGET" ] && [ "$G2" = "$TARGET" ] && [ "$G3" = "$TARGET" ] \
  && ok "Git (infra/eks/upgrade.auto.tfvars.json) says $TARGET for control plane, add-ons and nodes" \
  || bad "Git says $G1 / $G2 / $G3 but the request is $TARGET. Raise all three in a pull request first, merge it, then run the job"

# 3. cluster state
st="$(aw eks describe-cluster --name "$CLUSTER" --query cluster.status --output text)"
live="$(aw eks describe-cluster --name "$CLUSTER" --query cluster.version --output text)"
[ "$st" = "ACTIVE" ] && ok "cluster status ACTIVE" || bad "cluster status is '$st'"
if [ "$live" = "$OLD" ]; then ok "live control plane is $OLD"
elif [ "${RESUMING:-0}" = 1 ] && [ "$live" = "$TARGET" ]; then info "resuming: control plane already on $TARGET"
else bad "live control plane is '$live' (expected $OLD)"; fi

# 4. capacity: free IPs in the node subnets, headroom in the node group for replacement nodes
for n in $(aw ec2 describe-subnets --filters "Name=tag:Name,Values=${CLUSTER}-public-*" --query "Subnets[].AvailableIpAddressCount" --output text); do
  [ "$n" -ge 30 ] && ok "subnet has $n free IP addresses" || bad "a node subnet has only $n free IP addresses"
done
read -r DES MAX < <(aw eks describe-nodegroup --cluster-name "$CLUSTER" --nodegroup-name "${CLUSTER}-default" --query "nodegroup.scalingConfig.[desiredSize,maxSize]" --output text)
[ "${MAX:-0}" -ge $(( ${DES:-0} + 1 )) ] && ok "node group has headroom for a replacement node (desired $DES, max $MAX)" || bad "node group max ($MAX) leaves no room for a replacement node (desired $DES)"

# 5. every add-on has an EKS default version for the target
for a in $(aw eks list-addons --cluster-name "$CLUSTER" --query "addons[]" --output text); do
  d="$(aw eks describe-addon-versions --addon-name "$a" --kubernetes-version "$TARGET" --query "addons[0].addonVersions[?compatibilities[0].defaultVersion].addonVersion | [0]" --output text)"
  { [ -n "$d" ] && [ "$d" != "None" ]; } && ok "add-on $a has default version $d for $TARGET" || bad "add-on $a has no version for $TARGET"
done

# 6. this server can reach the Kubernetes API (its public IP must be in the allow-list)
myip="$(curl -s https://checkip.amazonaws.com | tr -d '\r\n')"
aw eks describe-cluster --name "$CLUSTER" --query "cluster.resourcesVpcConfig.publicAccessCidrs" --output text | tr '\t' '\n' | grep -qx "$myip/32" \
  && ok "this server ($myip) is in the API allow-list" || bad "this server ($myip) is NOT in the API allow-list. Run ACTION=SYNC_ACCESS first"

# 7. freeze flag
fr="$(aw ssm get-parameter --name /petclinic/change-freeze --query Parameter.Value --output text)"
info "change freeze flag is currently '${fr:-unknown}'"

echo; [ "$FAIL" -eq 0 ] && echo "GATES: all passed" || echo "GATES: $FAIL failed"
[ "$FAIL" -eq 0 ]
