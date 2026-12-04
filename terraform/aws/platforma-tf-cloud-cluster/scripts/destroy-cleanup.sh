#!/usr/bin/env bash
# Destroy-time cleanup of platforma-tf-cloud-cluster for AWS.
#
# Terraform runs it after the Gateway is deleted and before the controllers are uninstalled.
# 1. Wait until the AWS Load Balancer Controller deletes the load balancers of the cluster.
# 2. Delete the target groups that the controller leaves. Then delete the security groups that
#    the controller made: the Gateway gives the controller its own security group, so the
#    controller makes none, and this step is a fallback for objects of older installations.
# 3. Wait until external-dns deletes its records from the zone.
#
# It touches only these resources:
#   - load balancers and target groups with the tag elbv2.k8s.aws/cluster=<cluster> (the tag
#     only: the cluster name is unique in the account and the region);
#   - security groups with that tag in the VPC of the cluster;
#   - external-dns records of this cluster. external-dns uses the cluster name as its owner ID
#     (txtOwnerId in dns.tf).
# A security group that stays blocks the destroy of the VPC, so the script fails when one stays.
#
# Environment (cleanup.tf sets it):
#   CLUSTER: the name of the EKS cluster;
#   REGION: the AWS region;
#   VPC_ID: the VPC of the cluster;
#   ZONE_ID: the Route 53 zone of external-dns, empty without DNS;
#   TIMEOUT_SECONDS: the maximum time of all waits together, in seconds;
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
  # A failed delete does not stop the cleanup: the controller can delete the same target group
  # at the same time. A target group that stays does not block the destroy of the VPC.
  "${AWS[@]}" elbv2 delete-target-group --target-group-arn "$tg" || true
done

sgs=$("${AWS[@]}" ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag:elbv2.k8s.aws/cluster,Values=$CLUSTER" \
  --query 'SecurityGroups[].GroupId' --output text)
# A security group stays in use for some time after its load balancer is deleted, so the
# delete is retried until the deadline. The controller can delete the same group at the same
# time: a group that is already gone counts as deleted.
for sg in $sgs; do
  [ "$sg" = "None" ] && continue
  until err=$("${AWS[@]}" ec2 delete-security-group --group-id "$sg" 2>&1 >/dev/null) \
    || [[ "$err" == *InvalidGroup.NotFound* ]]; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      log "timeout: security group $sg of $CLUSTER is still in use. It blocks the destroy of VPC $VPC_ID"
      exit 1
    fi
    log "security group $sg is in use, retry"
    sleep 10
  done
  log "deleted security group $sg"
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
