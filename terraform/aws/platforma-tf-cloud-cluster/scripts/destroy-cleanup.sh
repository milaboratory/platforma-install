#!/usr/bin/env bash
# Destroy-time cleanup of platforma-tf-cloud-cluster for AWS.
#
# Terraform runs it after the Gateway is deleted and before the controllers are uninstalled.
# 1. Wait until the AWS Load Balancer Controller deletes the load balancers of the cluster.
# 2. Delete the target groups and the security groups that the controller leaves.
# 3. Wait until external-dns deletes its records from the zone.
#
# It touches only resources with the tag elbv2.k8s.aws/cluster=<cluster> in the VPC of the
# cluster, and only external-dns records of this cluster. external-dns uses the cluster name as
# its owner ID (txtOwnerId in dns.tf).
#
# Environment (cleanup.tf sets it):
#   CLUSTER: the name of the EKS cluster;
#   REGION: the AWS region;
#   VPC_ID: the VPC of the cluster;
#   ZONE_ID: the Route 53 zone of external-dns, empty without DNS;
#   TIMEOUT_SECONDS: the maximum time of all waits, in seconds;
#   CLEANUP_AWS_PROFILE: optional. An AWS CLI profile. Empty = the AWS credentials of the
#     environment.
set -euo pipefail

: "${CLUSTER:?}" "${REGION:?}" "${VPC_ID:?}" "${TIMEOUT_SECONDS:?}"
ZONE_ID="${ZONE_ID:-}"
AWS=(aws --region "$REGION")
if [ -n "${CLEANUP_AWS_PROFILE:-}" ]; then AWS+=(--profile "$CLEANUP_AWS_PROFILE"); fi

log() { echo "destroy-cleanup: $*" >&2; }

tagged_arns() {
  "${AWS[@]}" resourcegroupstaggingapi get-resources \
    --tag-filters "Key=elbv2.k8s.aws/cluster,Values=$CLUSTER" \
    --resource-type-filters "$1" \
    --query 'ResourceTagMappingList[].ResourceARN' --output text
}

# SECONDS: the number of seconds since the start of the script (a bash variable).
deadline=$((SECONDS + TIMEOUT_SECONDS))

# 1. Load balancers.
while :; do
  lbs=$(tagged_arns elasticloadbalancing:loadbalancer)
  if [ -z "$lbs" ] || [ "$lbs" = "None" ]; then
    log "no load balancers of $CLUSTER"
    break
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    log "timeout: load balancers still exist: $lbs"
    exit 1
  fi
  log "waiting for the controller to delete: $lbs"
  sleep 10
done

# 2. Target groups and security groups that the controller leaves.
for tg in $(tagged_arns elasticloadbalancing:targetgroup); do
  [ "$tg" = "None" ] && continue
  log "delete target group $tg"
  "${AWS[@]}" elbv2 delete-target-group --target-group-arn "$tg" || true
done

sgs=$("${AWS[@]}" ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag:elbv2.k8s.aws/cluster,Values=$CLUSTER" \
  --query 'SecurityGroups[].GroupId' --output text)
for sg in $sgs; do
  [ "$sg" = "None" ] && continue
  for i in $(seq 1 30); do
    if "${AWS[@]}" ec2 delete-security-group --group-id "$sg" 2>/dev/null; then
      log "deleted security group $sg"
      break
    fi
    log "security group $sg is in use, retry $i"
    sleep 10
  done
done

# 3. DNS records of external-dns. Its TXT records name the owner: the cluster.
if [ -n "$ZONE_ID" ]; then
  while :; do
    n=$("${AWS[@]}" route53 list-resource-record-sets --hosted-zone-id "$ZONE_ID" \
      --query "length(ResourceRecordSets[?Type=='TXT' && contains(to_string(ResourceRecords), 'external-dns/owner=${CLUSTER}')])" \
      --output text)
    if [ "$n" = "0" ]; then
      log "no external-dns records of $CLUSTER in $ZONE_ID"
      break
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      log "timeout: $n external-dns records of $CLUSTER are still in $ZONE_ID"
      exit 1
    fi
    log "waiting for external-dns to delete $n records"
    sleep 15
  done
fi
