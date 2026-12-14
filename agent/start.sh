#!/usr/bin/env bash
# Start the Node Agent (picks the amd64 or arm64 binary; runs in the background by default)
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

detect_arch() {
  local m
  m="$(uname -m)"
  case "$m" in
    x86_64|amd64) echo "linux-amd64" ;;
    aarch64|arm64) echo "linux-arm64" ;;
    *)
      echo "Unsupported architecture: $m (only linux/amd64 and linux/arm64)" >&2
      exit 1
      ;;
  esac
}

ARCH="$(detect_arch)"
BIN="$DIR/bin/jf-agent-$ARCH"
PIDFILE="$DIR/run/jf-agent.pid"
LOG="$DIR/run/jf-agent.log"
CONFIG="${JF_AGENT_CONFIG:-$DIR/agent.yaml}"

if [[ ! -x "$BIN" ]]; then
  echo "Binary not found: $BIN" >&2
  echo "From the release directory (parent of this directory), run: VERSION=<version> ./build.sh" >&2
  exit 1
fi

if [[ ! -f "$CONFIG" ]]; then
  if [[ -f agent.yaml.example ]]; then
    cp agent.yaml.example "$CONFIG"
    echo "Created $CONFIG from agent.yaml.example. Edit it if needed, then restart."
  else
    echo "Missing config file: $CONFIG" >&2
    exit 1
  fi
fi

mkdir -p run/tmp
# PyInstaller onefile extracts into TMPDIR. On CentOS, /tmp is often noexec, which causes:
#   libz.so.1: failed to map segment from shared object
export TMPDIR="$DIR/run/tmp"
export TEMP="$TMPDIR"
export TMP="$TMPDIR"
export JF_AGENT_CONFIG="$CONFIG"

# Foreground (for debugging)
if [[ "${1:-}" == "--foreground" ]] || [[ "${1:-}" == "-f" ]]; then
  exec "$BIN"
fi

if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "Agent is already running (pid $(cat "$PIDFILE"))"
  exit 0
fi

nohup env TMPDIR="$TMPDIR" TEMP="$TMPDIR" TMP="$TMPDIR" JF_AGENT_CONFIG="$CONFIG" \
  "$BIN" >> "$LOG" 2>&1 &
echo $! > "$PIDFILE"
echo "Agent started in the background pid=$(cat "$PIDFILE")"
echo "Log: $LOG"
echo "Metrics: http://$(hostname -I 2>/dev/null | awk '{print $1}' || echo 127.0.0.1):$(grep -E '^port:' "$CONFIG" | awk '{print $2}' || echo 9105)/metrics"
echo "Stop: ./stop.sh"
