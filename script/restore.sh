#!/bin/bash
set -euo pipefail

# Avoid MSYS path rewriting when running docker volume mounts from Git Bash.
if [ -n "${MSYSTEM:-}" ]; then
  export MSYS_NO_PATHCONV=1
  export MSYS2_ARG_CONV_EXCL="*"
fi

COMPOSE_ENV_FILE=".env"
if [ ! -f "$COMPOSE_ENV_FILE" ]; then
  echo "[ERROR] .env file not found in project root."
  exit 1
fi

# shellcheck disable=SC1090
source "$COMPOSE_ENV_FILE"

: "${MYSQL_USER:?MYSQL_USER is required}"
: "${MYSQL_PASSWORD:?MYSQL_PASSWORD is required}"
: "${MYSQL_DATABASE:?MYSQL_DATABASE is required}"
: "${RESTIC_PASSWORD:?RESTIC_PASSWORD is required}"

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

NON_ROOT_MODE=0
OWNERSHIP_INCOMPLETE=0

if [ "$EUID" -ne 0 ]; then
  if [ "${ALLOW_NON_ROOT_RESTORE:-0}" != "1" ]; then
    echo "[ERROR] This script must run with sudo/root privileges."
    echo "        For local Windows/Git Bash testing only: ALLOW_NON_ROOT_RESTORE=1"
    exit 1
  fi
  NON_ROOT_MODE=1
  echo "[WARN] Running in non-root restore mode."
fi

PROJECT_DIR="$(pwd)"
RESTORE_DIR="$PROJECT_DIR/script/logs/restore_tmp_$(date +%Y%m%d_%H%M%S)"

echo "=========================================="
echo " System restore workflow (Restic)"
echo "=========================================="

echo "[1/7] Available snapshots:"
docker run --rm \
  -v "$PROJECT_DIR/docker/backup/repo:/mnt/restic_repo" \
  -e RESTIC_PASSWORD="$RESTIC_PASSWORD" \
  restic/restic snapshots -r /mnt/restic_repo < /dev/null

SNAPSHOT_ID="${1:-${RESTORE_SNAPSHOT_ID:-}}"

if [ -z "$SNAPSHOT_ID" ]; then
  if [ -t 0 ]; then
    echo ""
    read -r -p ">> Enter snapshot ID to restore [latest]: " SNAPSHOT_ID
    SNAPSHOT_ID="${SNAPSHOT_ID:-latest}"
  else
    SNAPSHOT_ID="latest"
    echo "[INFO] Non-interactive session detected. Using snapshot ID: $SNAPSHOT_ID"
  fi
else
  echo "[INFO] Snapshot selected: $SNAPSHOT_ID"
fi

if [ -z "$SNAPSHOT_ID" ]; then
  echo "[ERROR] Snapshot ID is required."
  exit 1
fi

mkdir -p "$RESTORE_DIR"
echo "[2/7] Restoring snapshot into temporary folder..."
docker run --rm \
  -v "$PROJECT_DIR/docker/backup/repo:/mnt/restic_repo" \
  -v "$RESTORE_DIR:/data" \
  -e RESTIC_PASSWORD="$RESTIC_PASSWORD" \
  restic/restic restore "$SNAPSHOT_ID" --target /data -r /mnt/restic_repo < /dev/null
echo "[OK] Snapshot extracted."

echo "[3/7] Stopping services..."
docker compose --env-file "$COMPOSE_ENV_FILE" down
sleep 5

restore_folder() {
  local target="$1"
  local source="$2"

  if [ ! -d "$source" ]; then
    echo "[ERROR] Restore source not found: $source"
    exit 1
  fi

  if [ -d "$target" ]; then
    rm -rf "${target:?}"/*
  else
    mkdir -p "$target"
  fi

  cp -r "$source/." "$target/"
}

echo "[4/7] Restoring filesystem data..."
restore_folder "$PROJECT_DIR/docker/nextcloud/html" "$RESTORE_DIR/data/html"
restore_folder "$PROJECT_DIR/docker/nextcloud/data" "$RESTORE_DIR/data/ncdata"
restore_folder "$PROJECT_DIR/docker/nextcloud/config" "$RESTORE_DIR/data/ncconfig"
restore_folder "$PROJECT_DIR/docker/ldap/data" "$RESTORE_DIR/data/ldapdata"
restore_folder "$PROJECT_DIR/docker/ldap/config" "$RESTORE_DIR/data/ldapconfig"

if [ "$NON_ROOT_MODE" -eq 0 ]; then
  chown -R 82:82 "$PROJECT_DIR/docker/nextcloud"
  chown -R 999:999 "$PROJECT_DIR/docker/nextcloud/db"
  echo "[OK] Files restored and ownership corrected."
else
  echo "[INFO] Attempting ownership correction via helper container..."
  if docker run --rm \
    -v "$PROJECT_DIR/docker/nextcloud:/mnt/nextcloud" \
    alpine:3.20 sh -lc "chown -R 82:82 /mnt/nextcloud && chown -R 999:999 /mnt/nextcloud/db"; then
    echo "[OK] Ownership correction attempted via helper container."
  else
    echo "[WARN] Ownership correction could not be applied in non-root mode."
    OWNERSHIP_INCOMPLETE=1
  fi
fi

echo "[5/7] Restoring MariaDB dump..."
docker compose --env-file "$COMPOSE_ENV_FILE" up -d db
sleep 15

SQL_FILE="$RESTORE_DIR/data/exports/nextcloud-db.sql"
if [ ! -f "$SQL_FILE" ]; then
  SQL_FILE="$RESTORE_DIR/data/exports/db_backup.sql"
fi

if [ -f "$SQL_FILE" ]; then
  docker exec -i sclab_mariadb mariadb -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" < "$SQL_FILE"
  echo "[OK] Database restored."
else
  echo "[WARN] SQL export not found in snapshot."
fi

echo "[6/7] Starting full stack..."
docker compose --env-file "$COMPOSE_ENV_FILE" up -d

echo "[7/7] Verifying Nextcloud endpoint..."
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

if [ "$HTTP_CODE" != "200" ]; then
  echo "[ERROR] Restore validation failed. Nextcloud status endpoint returned: ${HTTP_CODE:-none}"
  if [ "$NON_ROOT_MODE" -eq 1 ]; then
    echo "        Non-root mode may require manual ownership correction."
    echo "        Recommended: sudo chown -R 82:82 docker/nextcloud && sudo chown -R 999:999 docker/nextcloud/db"
  fi
  exit 1
fi

if [ "$OWNERSHIP_INCOMPLETE" -eq 1 ]; then
  echo "[WARN] Restore completed, but ownership correction was not fully verified."
  exit 2
fi

echo "=========================================="
echo "[OK] Restore completed and validated"
echo "=========================================="
