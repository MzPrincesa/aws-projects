#!/usr/bin/env bash
# Usage: ./scripts/verify.sh            (run from the repository root)
#
# Checks all three deployed environments and prints PASS/FAIL per check:
#   1. Stack status           - parent stack is CREATE_COMPLETE / UPDATE_COMPLETE
#   2. Website                - the WebsiteURL output answers HTTP 200
#   3. Security controls      - IMDSv2 required, encrypted gp3 root volume,
#                               instance reachable through Systems Manager
#   4. Network isolation      - one VPC per environment, CIDRs do not overlap,
#                               no active VPC peering involving these VPCs
#
# Exit code is 0 only if every check passes, so CI can use it later.
# Needs: AWS CLI v2 (configured), curl, python3.
#
# NOTE: no `set -e` on purpose. We want every check to run and be reported,
# not to stop at the first failure.
set -uo pipefail

REGION="${AWS_REGION:-us-east-1}"
ENVS=(dev staging prod)
FAILS=0

pass() { echo "  PASS  $1"; }
fail() { echo "  FAIL  $1"; FAILS=$((FAILS + 1)); }

echo "Verifying EduTech environments in ${REGION}"

# ---------------------------------------------------------------- 1 + 2 + 3
for ENV in "${ENVS[@]}"; do
  echo
  echo "===== ${ENV} ====="
  STACK="edutech-${ENV}"

  # 1. Stack status
  STATUS="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query 'Stacks[0].StackStatus' --output text --region "$REGION" 2>/dev/null || true)"
  case "$STATUS" in
    CREATE_COMPLETE|UPDATE_COMPLETE) pass "stack ${STACK} is ${STATUS}" ;;
    "") fail "stack ${STACK} not found" ;;
    *)  fail "stack ${STACK} is ${STATUS}" ;;
  esac

  # 2. Website answers HTTP 200
  URL="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='WebsiteURL'].OutputValue" \
    --output text --region "$REGION" 2>/dev/null || true)"
  if [ -z "$URL" ] || [ "$URL" = "None" ]; then
    fail "no WebsiteURL output found"
  else
    CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$URL" || true)"
    if [ "$CODE" = "200" ]; then pass "website ${URL} returned HTTP 200"
    else fail "website ${URL} returned HTTP ${CODE:-none}"; fi
  fi

  # 3. Security controls on every running instance in this environment.
  # Nested stacks are named edutech-<env>-<LogicalId>-<random>, and CloudFormation
  # tags what it creates with that name, so we find resources by tag.
  IDS="$(aws ec2 describe-instances \
    --filters "Name=tag:aws:cloudformation:stack-name,Values=edutech-${ENV}-*" \
              "Name=instance-state-name,Values=running" \
    --query 'Reservations[].Instances[].InstanceId' --output text --region "$REGION" 2>/dev/null || true)"

  if [ -z "$IDS" ]; then
    fail "no running instance found for ${ENV}"
  else
    for ID in $IDS; do
      TOKENS="$(aws ec2 describe-instances --instance-ids "$ID" \
        --query 'Reservations[0].Instances[0].MetadataOptions.HttpTokens' \
        --output text --region "$REGION" 2>/dev/null || true)"
      if [ "$TOKENS" = "required" ]; then pass "${ID}: IMDSv2 required"
      else fail "${ID}: IMDSv2 not required (HttpTokens=${TOKENS:-unknown})"; fi

      VOLS="$(aws ec2 describe-volumes \
        --filters "Name=attachment.instance-id,Values=${ID}" \
        --query 'Volumes[].[Encrypted,VolumeType]' --output text --region "$REGION" 2>/dev/null || true)"
      if [ -z "$VOLS" ]; then
        fail "${ID}: no attached volumes found"
      elif echo "$VOLS" | awk '$1!="True" || $2!="gp3" {bad=1} END {exit bad+0}'; then
        pass "${ID}: all volumes encrypted and gp3"
      else
        fail "${ID}: a volume is unencrypted or not gp3"
      fi

      PING="$(aws ssm describe-instance-information \
        --filters "Key=InstanceIds,Values=${ID}" \
        --query 'InstanceInformationList[0].PingStatus' \
        --output text --region "$REGION" 2>/dev/null || true)"
      if [ "$PING" = "Online" ]; then pass "${ID}: reachable through Systems Manager"
      else fail "${ID}: Systems Manager status is '${PING:-none}' (new instances can take a few minutes to register - retry)"; fi
    done
  fi
done

# ------------------------------------------------------------------------ 4
echo
echo "===== isolation ====="
VPC_IDS=()
CIDRS=()
for ENV in "${ENVS[@]}"; do
  ROWS="$(aws ec2 describe-vpcs \
    --filters "Name=tag:aws:cloudformation:stack-name,Values=edutech-${ENV}-*" \
    --query 'Vpcs[].[VpcId,CidrBlock]' --output text --region "$REGION" 2>/dev/null || true)"
  COUNT="$(printf '%s\n' "$ROWS" | grep -c . || true)"
  if [ "$COUNT" = "1" ]; then
    VPC_IDS+=("$(echo "$ROWS" | awk '{print $1}')")
    CIDRS+=("$(echo "$ROWS" | awk '{print $2}')")
    pass "${ENV}: exactly one VPC ($(echo "$ROWS" | awk '{print $1" "$2}'))"
  else
    fail "${ENV}: expected exactly 1 VPC, found ${COUNT}"
  fi
done

if [ "${#CIDRS[@]}" -ge 2 ]; then
  if python3 - "${CIDRS[@]}" <<'PY'
import ipaddress, itertools, sys
nets = [ipaddress.ip_network(c) for c in sys.argv[1:]]
bad = [(a, b) for a, b in itertools.combinations(nets, 2) if a.overlaps(b)]
for a, b in bad:
    print(f"overlap: {a} and {b}")
sys.exit(1 if bad else 0)
PY
  then pass "VPC CIDR ranges do not overlap"
  else fail "VPC CIDR ranges overlap"; fi
fi

if [ "${#VPC_IDS[@]}" -ge 1 ]; then
  JOINED="$(IFS=,; echo "${VPC_IDS[*]}")"
  PEERS=""
  for SIDE in requester-vpc-info.vpc-id accepter-vpc-info.vpc-id; do
    OUT="$(aws ec2 describe-vpc-peering-connections \
      --filters "Name=${SIDE},Values=${JOINED}" \
                "Name=status-code,Values=active,pending-acceptance,provisioning" \
      --query 'VpcPeeringConnections[].VpcPeeringConnectionId' \
      --output text --region "$REGION" 2>/dev/null || true)"
    PEERS="${PEERS}${OUT}"
  done
  PEERS="$(echo "$PEERS" | tr -d '[:space:]')"
  if [ -z "$PEERS" ]; then pass "no active VPC peering involving these VPCs"
  else fail "VPC peering connection found involving these VPCs"; fi
fi

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL CHECKS PASSED"; exit 0
else echo "${FAILS} CHECK(S) FAILED"; exit 1; fi