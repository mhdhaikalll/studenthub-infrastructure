#!/bin/sh
# Writes .env.pi-rehearsal: the Raspberry Pi configuration, run on this machine as
# a second, separate stack (own project name, volumes, ports and backup folder),
# next to the normal one. Passwords are copied from .env (volumes are separate).
set -eu
cd "$(dirname "$0")/.."
[ -f .env ] || { echo "run scripts/gen-env.sh first" >&2; exit 1; }
if [ -f .env.pi-rehearsal ]; then echo ".env.pi-rehearsal exists; delete it to regenerate." >&2; exit 1; fi
# SMTP_* and MAIL_FROM are dropped so a rehearsal never emails real people: it uses Mailpit.
grep -vE '^(COMPOSE_|IMAGE_TAG|PUBLIC_ORIGIN|PROXY_PORT|MAILPIT_PORT|GRAFANA_PORT|PROMETHEUS_PORT|BACKUP_DIR|SMTP_URL|MAIL_FROM)=' .env > .env.pi-rehearsal
cat >> .env.pi-rehearsal <<'CONF'

# --- Raspberry Pi rehearsal on Docker Desktop ---
COMPOSE_PROJECT_NAME=studenthub-pi
# ":" separates COMPOSE_FILE entries on Windows too (its default there is ";").
COMPOSE_PATH_SEPARATOR=:
# Drop ":compose.arm64.yml" for a fast native (x86) run of the Pi configuration.
COMPOSE_FILE=compose.yml:compose.pi.yml:compose.arm64.yml
COMPOSE_PROFILES=monitoring
IMAGE_TAG=arm64
PUBLIC_ORIGIN=http://localhost:8180
PROXY_PORT=8180
MAILPIT_PORT=8125
GRAFANA_PORT=3101
PROMETHEUS_PORT=9190
BACKUP_DIR=./backup/dumps-pi
CONF
chmod 600 .env.pi-rehearsal
mkdir -p backup/dumps-pi
echo "wrote .env.pi-rehearsal"
