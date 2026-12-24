#!/bin/sh
# Fails if a workflow that outsiders can trigger uses the Pi's own runner: a pull
# request would then run a stranger's code on the Pi (cicd-plan.md section 10, rule 2).
set -eu
dir="${1:-$(dirname "$0")/../.github/workflows}"
bad=0
for f in "$dir"/*.yml "$dir"/*.yaml; do
  [ -f "$f" ] || continue
  # Ignore comments, so a workflow may explain the rule.
  body=$(sed -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#.*$//' "$f")
  if printf '%s\n' "$body" | grep -qE 'self-hosted|studenthub-pi' &&
    printf '%s\n' "$body" | grep -qE 'pull_request|issue_comment'; then
    echo "::error file=$f::Runs on pull_request or issue_comment and uses the Pi's runner"
    bad=1
  fi
done
[ "$bad" -eq 0 ] && echo "ok: no outside trigger reaches the Pi's runner"
exit "$bad"
