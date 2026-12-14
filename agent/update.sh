#!/usr/bin/env bash
# Upgrade the Node Agent binary (keeps agent.yaml)
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

detect_arch() {
  local m
  m="$(uname -m)"
  case "$m" in
    x86_64|amd64) echo "linux-amd64" ;;
    aarch64|arm64) echo "linux-arm64" ;;
    *) echo "Unsupported architecture: $m" >&2; exit 1 ;;
  esac
}

usage() {
  cat <<EOF
Usage: ./update.sh [--from PATH]

Upgrade the local Agent binary. agent.yaml and the listen-port settings are kept.

  --from PATH   Copy bin/ from a newer release/agent directory (recommended)
  -h, --help    Show this help

Examples:
  ./update.sh --from /opt/jf-monitor-1.2.0-release/agent
  ./update.sh                    # Restart after bin/ was replaced manually
EOF
}

FROM_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) FROM_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

ARCH="$(detect_arch)"
BIN="$DIR/bin/jf-agent-$ARCH"

if [[ -n "$FROM_DIR" ]]; then
  FROM_DIR="$(cd "$FROM_DIR" && pwd)"
  src="$FROM_DIR/bin/jf-agent-$ARCH"
  if [[ ! -f "$src" ]]; then
    echo "Not found: $src" >&2
    exit 1
  fi
  mkdir -p "$DIR/bin"
  echo "==> Copying $(basename "$src")"
  cp "$src" "$BIN"
  chmod +x "$BIN"
  [[ -f "$FROM_DIR/VERSION" ]] && cp "$FROM_DIR/VERSION" "$DIR/VERSION"
fi

if [[ ! -x "$BIN" ]]; then
  echo "Executable not found: $BIN" >&2
  exit 1
fi

echo "==> Stopping the previous Agent..."
"$DIR/stop.sh" || true

echo "==> Starting the new Agent..."
"$DIR/start.sh"

ver="$(cat "$DIR/VERSION" 2>/dev/null || echo unknown)"
echo "Agent upgrade complete, version: $ver"
