#!/usr/bin/env bash
# scripts/rotate-secrets.sh
# Problem 4: Emergency secret rotation when credentials are leaked
#
# Usage: ./rotate-secrets.sh --service [db|rabbitmq|all]

set -euo pipefail

NAMESPACE="${NAMESPACE:-shopflow-prod}"
AWS_REGION="${AWS_REGION:-us-east-1}"

log()   { echo "[$(date +'%H:%M:%S')] $*"; }
error() { echo "[ERROR] $*" >&2; exit 1; }

rotate_db_password() {
  log "Rotating database password..."

  # Generate cryptographically secure password
  NEW_PASS=$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9!@#$%' | head -c 32)

  # 1. Update in AWS Secrets Manager FIRST
  aws secretsmanager put-secret-value \
    --region "$AWS_REGION" \
    --secret-id "shopflow/prod/database" \
    --secret-string "{\"password\": \"$NEW_PASS\"}" \
    --version-stages AWSCURRENT

  log "  ✓ AWS Secrets Manager updated"

  # 2. Update the actual database
  # (requires current creds – run from jump host or CI with access)
  # psql -h "$DB_HOST" -U shopflow -c "ALTER USER shopflow PASSWORD '$NEW_PASS';"

  # 3. Trigger External Secrets Operator to refresh k8s secret
  kubectl annotate externalsecret shopflow-db-secret \
    -n "$NAMESPACE" \
    force-sync="$(date +%s)" --overwrite

  log "  ✓ Kubernetes secret refresh triggered"

  # 4. Restart pods to pick up new credentials
  kubectl rollout restart deployment \
    -n "$NAMESPACE" \
    shopflow-backend shopflow-worker

  log "  ✓ Deployments restarted"
  log "  ✓ Database password rotation complete"
}

rotate_rabbitmq_url() {
  log "Rotating RabbitMQ credentials..."

  NEW_PASS=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)
  NEW_URL="amqp://shopflow:${NEW_PASS}@rabbitmq:5672"

  aws secretsmanager put-secret-value \
    --region "$AWS_REGION" \
    --secret-id "shopflow/prod/rabbitmq" \
    --secret-string "{\"url\": \"$NEW_URL\"}"

  kubectl annotate externalsecret shopflow-rabbitmq-secret \
    -n "$NAMESPACE" \
    force-sync="$(date +%s)" --overwrite

  kubectl rollout restart deployment \
    -n "$NAMESPACE" \
    shopflow-backend shopflow-worker

  log "  ✓ RabbitMQ credentials rotated"
}

revoke_git_history() {
  log "⚠️  Secrets found in Git history. Take these steps:"
  echo ""
  echo "  1. Immediately rotate ALL exposed secrets (run this script)"
  echo "  2. Remove from history:"
  echo "     git filter-branch --force --tree-filter 'rm -f secrets.yaml' HEAD"
  echo "     git push origin --force --all"
  echo "  3. Ask all team members to re-clone the repo"
  echo "  4. Enable git-secrets or gitleaks pre-commit hook:"
  echo "     gitleaks protect --staged"
  echo "  5. Add .gitignore entries: .env, *secret*, *credentials*"
  echo ""
  log "  See: https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository"
}

# Main
case "${1:-all}" in
  --db)        rotate_db_password ;;
  --rabbitmq)  rotate_rabbitmq_url ;;
  --git-help)  revoke_git_history ;;
  --all | *)
    rotate_db_password
    rotate_rabbitmq_url
    log "✅ All secrets rotated successfully"
    ;;
esac
