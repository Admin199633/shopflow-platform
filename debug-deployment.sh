#!/usr/bin/env bash
# scripts/debug-deployment.sh
# Problem 1: Debug "image not found" deployment failures
#
# Run after a failed deployment to diagnose what went wrong.

set -euo pipefail
NAMESPACE="${NAMESPACE:-shopflow-prod}"

log()  { echo -e "\033[0;32m[+]\033[0m $*"; }
warn() { echo -e "\033[1;33m[!]\033[0m $*"; }

# Check 1: Are pods stuck in ImagePullBackOff?
check_image_pull_errors() {
  log "=== Checking for ImagePullBackOff / ErrImagePull ==="
  kubectl get pods -n "$NAMESPACE" \
    --field-selector=status.phase!=Running \
    -o custom-columns='NAME:.metadata.name,STATUS:.status.phase,REASON:.status.containerStatuses[0].state.waiting.reason' \
    2>/dev/null || true

  echo ""
  log "Describe failing pods:"
  kubectl get pods -n "$NAMESPACE" | grep -E "ErrImage|ImagePull|Pending" | awk '{print $1}' | \
  while read -r pod; do
    echo "--- Pod: $pod ---"
    kubectl describe pod "$pod" -n "$NAMESPACE" | grep -A 5 "Events:"
  done
}

# Check 2: Does the image tag exist in the registry?
verify_image_tag() {
  local SERVICE="${1:-backend}"
  local TAG="${2:-latest}"
  local REGISTRY="ghcr.io/your-org/shopflow-${SERVICE}"

  log "=== Verifying image: ${REGISTRY}:${TAG} ==="

  # Inspect via Docker (requires auth)
  docker manifest inspect "${REGISTRY}:${TAG}" 2>/dev/null && \
    log "  ✓ Image exists in registry" || \
    warn "  ✗ Image NOT found: ${REGISTRY}:${TAG}"

  # Show recent tags
  log "Recent image tags in Helm values:"
  grep -r "tag:" helm/*/values.yaml | head -10
}

# Check 3: Is the registry secret present in the cluster?
check_registry_secret() {
  log "=== Checking registry pull secret ==="
  kubectl get secret regcred -n "$NAMESPACE" &>/dev/null && \
    log "  ✓ regcred secret exists" || \
    warn "  ✗ Pull secret 'regcred' not found in namespace $NAMESPACE"

  log "ServiceAccount imagePullSecrets:"
  kubectl get sa default -n "$NAMESPACE" -o jsonpath='{.imagePullSecrets}' 2>/dev/null || true
}

# Fix: Tag strategy helper
print_tag_strategy() {
  log "=== Recommended Image Tag Strategy ==="
  cat << 'EOF'
  NEVER use:    image:tag: latest          # mutable, causes cache bugs
  ALWAYS use:   image:tag: sha-<git-sha>   # immutable, traceable

  In CI (ci.yml), the build job produces tags:
    - sha-abc1234        ← primary tag used in manifests
    - branch-name        ← for tracking
    - latest             ← only on main, for convenience

  The CI pipeline's last step updates helm/*/values.yaml:
    sed -i "s|tag:.*|tag: sha-${{ github.sha }}|" helm/$svc/values.yaml
    git commit -m "chore: update images to sha-${{ github.sha }} [skip ci]"
    git push

  ArgoCD then picks up the manifest change and deploys the exact image.
EOF
}

main() {
  log "=== ShopFlow Deployment Debugger ==="
  check_image_pull_errors
  echo ""
  check_registry_secret
  echo ""
  verify_image_tag "${1:-backend}" "${2:-latest}"
  echo ""
  print_tag_strategy
}

main "$@"
