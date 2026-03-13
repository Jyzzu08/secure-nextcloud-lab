#!/bin/bash
set -euo pipefail

# Avoid MSYS path rewriting when running docker volume mounts from Git Bash.
if [ -n "${MSYSTEM:-}" ]; then
  export MSYS_NO_PATHCONV=1
  export MSYS2_ARG_CONV_EXCL="*"
fi

if [ "$EUID" -ne 0 ] && [ "${ALLOW_NON_ROOT_RESTORE:-0}" != "1" ]; then
  echo "[ERROR] This script must run with sudo/root privileges."
  echo "        For local Windows/Git Bash testing only: ALLOW_NON_ROOT_RESTORE=1"
  exit 1
fi

if [ -f .env ]; then
  # shellcheck disable=SC1091
  source .env
else
  echo "[ERROR] .env file not found in project root."
  exit 1
fi

: "${MYSQL_USER:?MYSQL_USER is required}"
: "${MYSQL_PASSWORD:?MYSQL_PASSWORD is required}"
: "${MYSQL_DATABASE:?MYSQL_DATABASE is required}"
: "${RESTIC_PASSWORD:?RESTIC_PASSWORD is required}"

PROJECT_DIR="$(pwd)"
RESTORE_DIR="$PROJECT_DIR/script/logs/restore_tmp_$(date +%Y%m%d_%H%M%S)"

echo "=========================================="
echo " System restore workflow (Restic)"
echo "=========================================="

echo "[1/6] Available snapshots:"
docker run --rm \
  -v "$PROJECT_DIR/docker/backup/repo:/mnt/restic_repo" \
  -e RESTIC_PASSWORD="$RESTIC_PASSWORD" \
  restic/restic snapshots -r /mnt/restic_repo

echo ""
read -r -p ">> Enter snapshot ID to restore: " SNAPSHOT_ID

if [ -z "$SNAPSHOT_ID" ]; then
  echo "[ERROR] Snapshot ID is required."
  exit 1
fi

mkdir -p "$RESTORE_DIR"
echo "[2/6] Restoring snapshot into temporary folder..."
docker run --rm \
  -v "$PROJECT_DIR/docker/backup/repo:/mnt/restic_repo" \
  -v "$RESTORE_DIR:/data" \
  -e RESTIC_PASSWORD="$RESTIC_PASSWORD" \
  restic/restic restore "$SNAPSHOT_ID" --target /data -r /mnt/restic_repo
echo "[OK] Snapshot extracted."

echo "[3/6] Stopping services..."
docker compose down
sleep 5

restore_folder() {
  local target="$1"
  local source="$2"

  if [ -d "$target" ]; then
    rm -rf "${target:?}"/*
  else
    mkdir -p "$target"
  fi

  cp -r "$source/." "$target/"
}

echo "[4/6] Restoring filesystem data..."
restore_folder "$PROJECT_DIR/docker/nextcloud/html" "$RESTORE_DIR/data/html"
restore_folder "$PROJECT_DIR/docker/nextcloud/data" "$RESTORE_DIR/data/ncdata"
restore_folder "$PROJECT_DIR/docker/nextcloud/config" "$RESTORE_DIR/data/ncconfig"
restore_folder "$PROJECT_DIR/docker/ldap/data" "$RESTORE_DIR/data/ldapdata"
restore_folder "$PROJECT_DIR/docker/ldap/config" "$RESTORE_DIR/data/ldapconfig"

if [ "$EUID" -eq 0 ]; then
  chown -R 82:82 "$PROJECT_DIR/docker/nextcloud"
  chown -R 999:999 "$PROJECT_DIR/docker/nextcloud/db"
  echo "[OK] Files restored and ownership corrected."
else
  echo "[WARN] Non-root restore mode: ownership correction skipped."
fi

echo "[5/6] Restoring MariaDB dump..."
docker compose up -d db
sleep 15

SQL_FILE="$RESTORE_DIR/data/exports/nextcloud-db.sql"
if [ ! -f "$SQL_FILE" ]; then
  SQL_FILE="$RESTORE_DIR/data/exports/db_backup.sql"
fi

if [ -f "$SQL_FILE" ]; then
  cat "$SQL_FILE" | docker exec -i sclab_mariadb mariadb -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE"
  echo "[OK] Database restored."
else
  echo "[WARN] SQL export not found in snapshot."
fi

echo "[6/6] Starting full stack..."
docker compose up -d

echo "=========================================="
echo "[OK] Restore completed"
echo "=========================================="

