#!/usr/bin/env bash
# Creates / removes the ALB Ingress and the Route 53 alias record for the application.
# Usage:  bash scripts/k8s-ingress.sh up        (OPEN=1 bash ... up   -> reachable from the whole internet)
#         bash scripts/k8s-ingress.sh down      (ALWAYS run before terraform destroy in infra/eks)
# Needs: the infra/dns stack applied, the controller installed (scripts/lbc-install.sh), AWS_PROFILE exported.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

REGION="${AWS_REGION:-ap-south-1}"
ACTION="${1:-}"
tf() { terraform -chdir=infra/dns output -raw "$1" | tr -d '\r'; }

CTX="$(kubectl config current-context | tr -d '\r')"
case "$CTX" in
  *petclinic-eks*) ;;
  *) echo "Refusing: kubectl context is '$CTX', not petclinic-eks."; exit 1 ;;
esac

HOSTNAME="$(tf hostname)"
ZONE_ID="$(tf zone_id)"

alb_dns() { kubectl -n petclinic get ingress petclinic -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null | tr -d '\r' || true; }

change_record() {   # $1 = UPSERT|DELETE   $2 = ALB dns name   $3 = ALB hosted zone id
  aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" --change-batch \
   '{"Changes":[{"Action":"'"$1"'","ResourceRecordSet":{"Name":"'"$HOSTNAME"'","Type":"A","AliasTarget":{"HostedZoneId":"'"$3"'","DNSName":"'"$2"'","EvaluateTargetHealth":false}}}]}' >/dev/null
}

case "$ACTION" in
  up)
    CERT_ARN="$(tf certificate_arn)"
    if [ "${OPEN:-0}" = "1" ]; then INBOUND="0.0.0.0/0"; else INBOUND="$(curl -s https://checkip.amazonaws.com | tr -d '\r\n')/32"; fi
    echo "Host: $HOSTNAME   Certificate: ${CERT_ARN##*/}   Allowed source: $INBOUND"

    sed -e "s|__CERT_ARN__|${CERT_ARN}|" -e "s|__HOSTNAME__|${HOSTNAME}|" -e "s|__INBOUND_CIDRS__|${INBOUND}|" k8s/ingress.yaml \
      | kubectl apply -f -

    echo "Waiting for the load balancer address (up to 5 minutes)..."
    DNS=""
    for _ in $(seq 1 30); do DNS="$(alb_dns)"; [ -n "$DNS" ] && break; sleep 10; done
    [ -n "$DNS" ] || { echo "No load balancer yet. Check: kubectl -n petclinic describe ingress petclinic ; kubectl -n kube-system logs deploy/aws-load-balancer-controller"; exit 1; }

    ALB_ZONE="$(aws elbv2 describe-load-balancers --region "$REGION" --query "LoadBalancers[?DNSName=='${DNS}'].CanonicalHostedZoneId" --output text | tr -d '\r')"
    change_record UPSERT "$DNS" "$ALB_ZONE"
    echo
    echo "ALB      : $DNS"
    echo "Record   : $HOSTNAME -> ALB (alias)"
    echo "Open     : https://$HOSTNAME   (allow 2-5 minutes for targets to become healthy and DNS to settle)"
    ;;
  down)
    DNS="$(alb_dns)"
    if [ -n "$DNS" ]; then
      ALB_ZONE="$(aws elbv2 describe-load-balancers --region "$REGION" --query "LoadBalancers[?DNSName=='${DNS}'].CanonicalHostedZoneId" --output text | tr -d '\r')"
      change_record DELETE "$DNS" "$ALB_ZONE" || echo "(DNS record already gone)"
    fi
    kubectl -n petclinic delete ingress petclinic --ignore-not-found
    echo "Waiting for the load balancer to be deleted (up to 5 minutes)..."
    for _ in $(seq 1 30); do
      LEFT="$(aws elbv2 describe-load-balancers --region "$REGION" --query "LoadBalancers[?contains(LoadBalancerName,'k8s-petclinic')].LoadBalancerName" --output text | tr -d '\r')"
      [ -z "$LEFT" ] && { echo "Load balancer deleted. Safe to run terraform destroy."; exit 0; }
      sleep 10
    done
    echo "A load balancer is still deleting. Wait, then re-run this command before terraform destroy."; exit 1
    ;;
  *) echo "usage: $0 up|down" >&2; exit 1 ;;
esac
