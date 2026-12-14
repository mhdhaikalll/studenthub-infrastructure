#!/bin/sh
# Installs the schedule and runs crond in the foreground. Container env is
# exported into the job, since crond starts jobs with an empty environment.
set -eu
env | grep -E '^(POSTGRES_|VECTOR_PASSWORD|BACKUP_)' | sed 's/^/export /' > /backup/env.sh
echo "${BACKUP_SCHEDULE:-0 */6 * * *} . /backup/env.sh && /backup/backup.sh >> /proc/1/fd/1 2>&1" > /etc/crontabs/root
exec crond -f -l 8
