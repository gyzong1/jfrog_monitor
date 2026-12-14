#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
PIDFILE="$DIR/run/jf-agent.pid"

if [[ -f "$PIDFILE" ]]; then
  pid="$(cat "$PIDFILE")"
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    sleep 0.5
    kill -9 "$pid" 2>/dev/null || true
    echo "Stopped Agent (pid $pid)"
  else
    echo "Agent is not running"
  fi
  rm -f "$PIDFILE"
else
  # Fall back to stopping by process name
  pkill -f "jf-agent-linux" 2>/dev/null && echo "Stopped Agent" || echo "No Agent is running"
fi
