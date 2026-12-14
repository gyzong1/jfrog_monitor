#!/usr/bin/env bash
# Reset the JF Monitor admin password on the host (when the password is forgotten and no recovery code is available).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SERVICE="${JF_MONITOR_SERVICE:-jf-monitor}"

if ! command -v docker >/dev/null 2>&1; then
  echo "docker is required." >&2
  exit 1
fi

if ! docker compose -f "$ROOT/docker-compose.yml" ps --status running -q "$SERVICE" 2>/dev/null | grep -q .; then
  echo "The service is not running. Run ./start.sh, then try again." >&2
  exit 1
fi

exec docker compose -f "$ROOT/docker-compose.yml" exec -T "$SERVICE" \
  python -m app.tools.reset_admin_password --data-dir /app/data
