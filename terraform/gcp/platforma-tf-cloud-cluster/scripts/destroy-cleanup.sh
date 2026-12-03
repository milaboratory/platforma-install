#!/usr/bin/env bash
# Destroy-time cleanup of platforma-tf-cloud-cluster (GCP).
# Input (environment): PROJECT_ID, ZONE, NETWORK, ADDRESS, TIMEOUT_SECONDS.
# cleanup.tf gives all of them. The default timeout is in the input
# destroy_cleanup.timeout_seconds.
# It touches only resources in the network NETWORK of the installation.
set -euo pipefail

: "${PROJECT_ID:?}" "${ZONE:?}" "${NETWORK:?}" "${ADDRESS:?}" "${TIMEOUT_SECONDS:?}"
deadline=$((SECONDS + TIMEOUT_SECONDS))

log() { echo "destroy-cleanup: $*" >&2; }

command -v gcloud >/dev/null || { log "gcloud is necessary on the machine that runs Terraform"; exit 1; }

# 1. Wait until the Gateway controller has deleted the forwarding rules on the static address.
#    No scope flag: the list has the global rules (external Gateway) and the regional rules
#    (internal Gateway).
while :; do
  rules=$(gcloud compute forwarding-rules list --project "$PROJECT_ID" \
    --filter="IPAddress=${ADDRESS}" --format="value(name)")
  [ -z "$rules" ] && break
  if [ "$SECONDS" -ge "$deadline" ]; then
    log "forwarding rules still use ${ADDRESS}: ${rules}"
    exit 1
  fi
  log "waiting for the load balancer to go: ${rules}"
  sleep 15
done

# 2. Network endpoint groups left in the network. A NEG that a backend service still uses cannot
#    be deleted; retry until the controller has deleted the backend service, or the time is out.
while :; do
  negs=$(gcloud compute network-endpoint-groups list --project "$PROJECT_ID" \
    --filter="network~/networks/${NETWORK}\$" --format="value(name,zone.basename())")
  [ -z "$negs" ] && break
  while read -r neg zone; do
    [ -z "$neg" ] && continue
    log "deleting NEG ${neg} (${zone})"
    gcloud compute network-endpoint-groups delete "$neg" --zone "$zone" --project "$PROJECT_ID" --quiet || true
  done <<<"$negs"
  if [ "$SECONDS" -ge "$deadline" ]; then
    log "NEGs are left in ${NETWORK}: ${negs}"
    exit 1
  fi
  sleep 10
done

# 3. Firewall rules of the GKE Gateway / NEG controllers in the network (names gkegw*, k8s-fw-*,
#    k8s2-*). GKE deletes its own cluster rules (gke-<cluster>-*) with the cluster.
fws=$(gcloud compute firewall-rules list --project "$PROJECT_ID" \
  --filter="network~/networks/${NETWORK}\$ AND (name~^gkegw OR name~^k8s-fw- OR name~^k8s2-)" --format="value(name)")
for fw in $fws; do
  log "deleting firewall rule ${fw}"
  gcloud compute firewall-rules delete "$fw" --project "$PROJECT_ID" --quiet || true
done

log "done"
