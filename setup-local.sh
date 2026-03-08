#!/usr/bin/env bash
# scripts/setup-local.sh
# Bootstraps local development environment

set -euo pipefail
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'

log()   { echo -e "${GREEN}[+]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[✗]${NC} $*" >&2; exit 1; }

# Check prerequisites
check_prereqs() {
  log "Checking prerequisites..."
  for cmd in docker docker-compose kubectl helm; do
    command -v "$cmd" &>/dev/null || error "$cmd is not installed"
    log "  ✓ $cmd found"
  done
}

# Create .env from template
setup_env() {
  if [[ ! -f .env ]]; then
    log "Creating .env from template..."
    cp .env.example .env
    warn "Edit .env with your local values before running!"
  else
    log ".env already exists, skipping."
  fi
}

# Start services
start_services() {
  log "Starting infrastructure services..."
  docker compose up -d postgres redis rabbitmq

  log "Waiting for services to be healthy..."
  timeout 60 bash -c 'until docker compose ps | grep -E "(postgres|redis|rabbitmq)" | grep -v "unhealthy" | grep "healthy" | wc -l | grep -q "3"; do sleep 2; done'

  log "Starting application services..."
  docker compose up -d backend worker frontend
}

# Verify everything is running
verify() {
  log "Verifying deployment..."
  sleep 5

  HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" http://localhost/health 2>/dev/null || echo "000")
  if [[ "$HTTP_STATUS" == "200" ]]; then
    log "✅ Frontend is up at http://localhost"
  else
    warn "Frontend health check returned HTTP $HTTP_STATUS"
  fi

  API_STATUS=$(curl -s http://localhost:3000/health 2>/dev/null | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','unknown'))" 2>/dev/null || echo "error")
  if [[ "$API_STATUS" == "ok" ]]; then
    log "✅ Backend API is healthy"
  else
    warn "Backend API status: $API_STATUS"
  fi
}

main() {
  log "=== ShopFlow Local Setup ==="
  check_prereqs
  setup_env
  start_services
  verify
  log ""
  log "🎉 ShopFlow is running!"
  log "   Frontend:     http://localhost"
  log "   Backend API:  http://localhost:3000"
  log "   RabbitMQ UI:  http://localhost:15672  (shopflow / shopflow_dev)"
  log ""
  log "   Start monitoring: docker compose --profile monitoring up -d"
  log "   Grafana:      http://localhost:3001  (admin / admin)"
}

main "$@"
