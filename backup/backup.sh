#!/bin/sh
# Dumps the platform DB, the chatbot vector DB and the uploads volume into
# /dumps/<timestamp>/, then deletes runs older than BACKUP_RETENTION_DAYS.
# Scheduled by crond in the backup container; run by hand with:
#   docker compose exec backup /backup/backup.sh
#
# Every run, successful or not, records its outcome as plain files in /status
# (a volume the backend mounts read-only for the admin System page):
#   last-run, last-result (ok|failed), last-failed-step, last-success,
#   last-size-bytes, last-duration-seconds
set -eu

status_dir=/status
started=$(date -u +%s)
stamp=$(date -u +%Y%m%dT%H%M%SZ)
dir="/dumps/$stamp"
step=prepare

# Written via a temp file and mv, so the backend never reads half a value.
put() {
  [ -d "$status_dir" ] || return 0
  printf '%s\n' "$2" > "$status_dir/.$1.tmp" && mv "$status_dir/.$1.tmp" "$status_dir/$1"
}

on_exit() {
  code=$?
  if [ "$code" -ne 0 ]; then
    put last-run "$started"
    put last-result failed
    put last-failed-step "$step"
    echo "[$stamp] backup FAILED at step: $step (exit $code)" >&2
  fi
}
trap on_exit EXIT

mkdir -p "$dir"
echo "[$stamp] backup start"

step=postgres
PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -h postgres -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  -Fc -f "$dir/postgres.dump"

step=vectors
PGPASSWORD="$VECTOR_PASSWORD" pg_dump -h vectors -U chatbot -d chatbot_vectors \
  -Fc -f "$dir/vectors.dump"

step=uploads
tar -czf "$dir/uploads.tar.gz" -C /uploads .

# Integrity: a dump that pg_restore cannot list is not a backup.
step=verify
pg_restore --list "$dir/postgres.dump" >/dev/null
pg_restore --list "$dir/vectors.dump" >/dev/null

step=record
finished=$(date -u +%s)
size_kb=$(du -sk "$dir" | cut -f1)
date -u +%s > /dumps/last-success
put last-run "$started"
put last-result ok
put last-failed-step ""
put last-success "$finished"
put last-size-bytes "$((size_kb * 1024))"
put last-duration-seconds "$((finished - started))"

step=prune
find /dumps -mindepth 1 -maxdepth 1 -type d -mtime +"${BACKUP_RETENTION_DAYS:-7}" -exec rm -rf {} +

echo "[$stamp] backup ok: $(du -sh "$dir" | cut -f1) in $((finished - started))s"
