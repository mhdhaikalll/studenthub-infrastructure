#!/bin/sh
# Writes .env for compose.yml with fresh random passwords. Refuses to overwrite.
set -eu
cd "$(dirname "$0")/.."
if [ -f .env ]; then
  echo ".env already exists; delete it first to regenerate (this changes DB passwords)." >&2
  exit 1
fi
rand() { openssl rand -hex 24; }
sed -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(rand)/" \
    -e "s/^VECTOR_PASSWORD=.*/VECTOR_PASSWORD=$(rand)/" \
    -e "s/^REDIS_PASSWORD=.*/REDIS_PASSWORD=$(rand)/" \
    -e "s/^GRAFANA_ADMIN_PASSWORD=.*/GRAFANA_ADMIN_PASSWORD=$(rand)/" \
    .env.example > .env
chmod 600 .env
echo "wrote .env"
