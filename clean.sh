#!/bin/bash
set -euo pipefail

echo "=========================================="
echo " Full workspace cleanup"
echo "=========================================="

echo "[1/4] Stopping Docker services..."
COMPOSE_ENV_FILE=".env"
if [ ! -f "$COMPOSE_ENV_FILE" ]; then
  COMPOSE_ENV_FILE=".env.example"
fi
docker compose --env-file "$COMPOSE_ENV_FILE" down

echo "[2/4] Removing generated data directories..."
rm_force() {
  if [ "${EUID:-1000}" -eq 0 ]; then
    rm -rf "$@"
  elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
    sudo rm -rf "$@"
  else
    rm -rf "$@"
  fi
}

rm_force docker/nextcloud/db/*
rm_force docker/nextcloud/config/*
rm_force docker/nextcloud/html/*
rm_force docker/nextcloud/data/*
rm_force docker/ldap/data/*
rm_force docker/ldap/config/*
rm_force docker/backup/repo/*
rm_force docker/backup/tmp/*
rm_force monitoring/grafana_data/*
rm_force monitoring/prometheus/data/*

echo "[3/4] Removing local secrets and logs..."
rm -f .env
rm -f docker/nginx/certs/*.key
rm -f docker/nginx/certs/*.crt
rm -rf script/logs/*

echo "[4/4] Restoring .gitkeep placeholders..."
create_gitkeep() {
  mkdir -p "$1"
  touch "$1/.gitkeep"
}

create_gitkeep "docker/nextcloud/db"
create_gitkeep "docker/nextcloud/config"
create_gitkeep "docker/nextcloud/html"
create_gitkeep "docker/nextcloud/data"
create_gitkeep "docker/ldap/data"
create_gitkeep "docker/ldap/config"
create_gitkeep "docker/backup/repo"
create_gitkeep "docker/backup/tmp"
create_gitkeep "docker/nginx/certs"
create_gitkeep "monitoring/grafana_data"
create_gitkeep "monitoring/prometheus/data"
create_gitkeep "script/logs"

echo "=========================================="
echo "[OK] Cleanup completed"
echo "=========================================="

