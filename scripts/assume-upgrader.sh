# Source this file (". scripts/assume-upgrader.sh"): switches the CURRENT shell to short-lived credentials of the upgrader role.
# Needs UPGRADER_ROLE_ARN. The credentials last one hour (role chaining limit), so every pipeline step assumes the role again.
_UP_OUT="$(aws sts assume-role --role-arn "$UPGRADER_ROLE_ARN" --role-session-name "eks-upgrade-${BUILD_NUMBER:-manual}" \
  --duration-seconds 3600 --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text)" \
  || { echo "cannot assume $UPGRADER_ROLE_ARN" >&2; return 1 2>/dev/null || exit 1; }
export AWS_ACCESS_KEY_ID="$(printf '%s' "$_UP_OUT" | cut -f1)"
export AWS_SECRET_ACCESS_KEY="$(printf '%s' "$_UP_OUT" | cut -f2)"
export AWS_SESSION_TOKEN="$(printf '%s' "$_UP_OUT" | cut -f3)"
unset _UP_OUT
