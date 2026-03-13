#!/bin/bash
set -euo pipefail

# Avoid MSYS path rewriting when running docker volume mounts from Git Bash.
if [ -n "${MSYSTEM:-}" ]; then
  export MSYS_NO_PATHCONV=1
  export MSYS2_ARG_CONV_EXCL="*"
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
DATE="$(date +%Y%m%d_%H%M%S)"
TMP_DIR="$PROJECT_DIR/script/logs/backup_tmp_$DATE"

mkdir -p "$TMP_DIR"

echo "=========================================="
echo " Full backup workflow (Restic)"
echo " Timestamp: $DATE"
echo "=========================================="

echo "[1/4] Exporting MariaDB database..."
docker exec sclab_mariadb mariadb-dump \
  -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" \
  --single-transaction --quick --lock-tables=false \
  > "$TMP_DIR/nextcloud-db.sql"
echo "[OK] MariaDB dump created."

echo "[2/4] Exporting LDAP directory..."
docker exec sclab_openldap slapcat > "$TMP_DIR/ldap-backup.ldif"
echo "[OK] LDAP export created."

if [ ! -f "$PROJECT_DIR/docker/backup/repo/config" ]; then
  echo "[INFO] Initializing Restic repository..."
  docker run --rm \
    -v "$PROJECT_DIR/docker/backup/repo:/mnt/restic_repo" \
    -e RESTIC_PASSWORD="$RESTIC_PASSWORD" \
    restic/restic init -r /mnt/restic_repo
fi

echo "[3/4] Sending snapshot to encrypted Restic repository..."
docker run --rm \
  --hostname sclab-backup-host \
  -v "$PROJECT_DIR/docker/backup/repo:/mnt/restic_repo" \
  -v "$PROJECT_DIR/docker/nextcloud/html:/data/html:ro" \
  -v "$PROJECT_DIR/docker/nextcloud/data:/data/ncdata:ro" \
  -v "$PROJECT_DIR/docker/nextcloud/config:/data/ncconfig:ro" \
  -v "$PROJECT_DIR/docker/ldap/data:/data/ldapdata:ro" \
  -v "$PROJECT_DIR/docker/ldap/config:/data/ldapconfig:ro" \
  -v "$TMP_DIR:/data/exports:ro" \
  -e RESTIC_PASSWORD="$RESTIC_PASSWORD" \
  restic/restic -r /mnt/restic_repo backup /data \
  --tag "full-backup" \
  --tag "manual"

echo "[OK] Restic snapshot created."

echo "[4/4] Cleaning temporary files..."
rm -rf "$TMP_DIR"

echo "=========================================="
echo "[OK] Backup completed successfully"
echo "=========================================="

