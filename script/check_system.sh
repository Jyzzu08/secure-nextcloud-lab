#!/bin/bash
set -euo pipefail

COMPOSE_ENV_FILE=".env"
if [ ! -f "$COMPOSE_ENV_FILE" ]; then
  echo "[ERROR] .env file not found in project root."
  echo "        Run: python3 setup.py"
  exit 1
fi

# shellcheck disable=SC1090
source "$COMPOSE_ENV_FILE"

: "${MYSQL_USER:?MYSQL_USER is required}"
: "${MYSQL_PASSWORD:?MYSQL_PASSWORD is required}"
: "${MYSQL_DATABASE:?MYSQL_DATABASE is required}"
: "${LDAP_BASE_DN:?LDAP_BASE_DN is required}"
: "${LDAP_ADMIN_PASSWORD:?LDAP_ADMIN_PASSWORD is required}"

if ! command -v docker >/dev/null 2>&1; then
  echo "[ERROR] docker command not found in PATH."
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "[ERROR] curl command not found in PATH."
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "[ERROR] Docker daemon is not running or is unreachable."
  exit 1
fi

PROJECT_DIR="$(pwd)"
DATE="$(date +%Y%m%d_%H%M%S)"
LOG_DIR="$PROJECT_DIR/script/logs"
LOG_FILE="$LOG_DIR/system_check_${DATE}.log"
ERRORS=0

mkdir -p "$LOG_DIR"

log() {
  echo "$1" | tee -a "$LOG_FILE"
}

log "==================================="
log "   SYSTEM HEALTH REPORT"
log "   Timestamp: $DATE"
log "==================================="
log ""

log "[1/5] Checking Docker services..."
REQUIRED_SERVICES=(
  openldap
  phpldapadmin
  db
  nextcloud
  nginx
  prometheus
  cadvisor
  grafana
  node_exporter
)

RUNNING_SERVICES="$(docker compose --env-file "$COMPOSE_ENV_FILE" ps --status running --services)"
for svc in "${REQUIRED_SERVICES[@]}"; do
  if echo "$RUNNING_SERVICES" | grep -qx "$svc"; then
    log "[OK] Service running: $svc"
  else
    log "[ERROR] Service not running: $svc"
    ERRORS=$((ERRORS + 1))
  fi
done

docker compose --env-file "$COMPOSE_ENV_FILE" ps --format "table {{.Service}}\t{{.Status}}\t{{.Ports}}" | tee -a "$LOG_FILE"
log ""

log "[2/5] Testing MariaDB connectivity..."
if docker exec sclab_mariadb mariadb-admin -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" ping >/dev/null 2>&1; then
  log "[OK] MariaDB responds correctly."
else
  log "[ERROR] MariaDB connection failed."
  ERRORS=$((ERRORS + 1))
fi
log ""

log "[3/5] Testing LDAP query..."
BIND_DN="cn=admin,${LDAP_BASE_DN}"
if docker exec sclab_openldap ldapsearch -x -D "$BIND_DN" -w "$LDAP_ADMIN_PASSWORD" -b "$LDAP_BASE_DN" -s base >/dev/null 2>&1; then
  log "[OK] LDAP query successful."
else
  log "[ERROR] LDAP query failed."
  ERRORS=$((ERRORS + 1))
fi
log ""

log "[4/5] Testing Nextcloud HTTPS endpoint..."
MAX_WAIT_SECONDS="${NEXTCLOUD_MAX_WAIT_SECONDS:-1200}"
SLEEP_SECONDS=10
ELAPSED=0
HTTP_CODE=""

while [ "$ELAPSED" -le "$MAX_WAIT_SECONDS" ]; do
  HTTP_CODE="$(curl -k -s -o /dev/null -w "%{http_code}" "https://localhost/status.php" || true)"
  if [ "$HTTP_CODE" = "200" ]; then
    break
  fi
  sleep "$SLEEP_SECONDS"
  ELAPSED=$((ELAPSED + SLEEP_SECONDS))
done

if [ "$HTTP_CODE" = "200" ]; then
  log "[OK] HTTPS endpoint responds with 200 (waited ${ELAPSED}s)."
elif [ "$HTTP_CODE" = "000" ] || [ -z "$HTTP_CODE" ]; then
  log "[ERROR] Could not connect to Nginx endpoint after ${ELAPSED}s."
  ERRORS=$((ERRORS + 1))
else
  log "[WARN] Unexpected HTTP code from Nextcloud endpoint after ${ELAPSED}s: $HTTP_CODE"
  ERRORS=$((ERRORS + 1))
fi
log ""

log "[5/5] Validating critical files..."
FILES=(
  "docker/nextcloud/config/config.php"
  "docker/nginx/certs/nextcloud.crt"
  ".env"
)

for f in "${FILES[@]}"; do
  if [ -f "$PROJECT_DIR/$f" ]; then
    log "[OK] Found: $f"
  else
    log "[ERROR] Missing: $f"
    ERRORS=$((ERRORS + 1))
  fi
done

log ""
log "==================================="
if [ "$ERRORS" -eq 0 ]; then
  log "STATUS: HEALTHY"
  log "==================================="
  exit 0
else
  log "STATUS: UNHEALTHY ($ERRORS error(s))"
  log "==================================="
  exit 1
fi
