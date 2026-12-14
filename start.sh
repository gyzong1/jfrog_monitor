#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

# .env is optional (advanced settings such as JF_MONITOR_PORT). Configure Artifactory on the Settings page after startup.
if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi
if [[ -z "${JF_MONITOR_IMAGE:-}" && -f VERSION ]]; then
  export JF_MONITOR_IMAGE="jf-monitor:$(tr -d '[:space:]' < VERSION)"
fi

if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
  echo "Install Docker and start it first." >&2
  exit 1
fi

mkdir -p "$ROOT/data" "$ROOT/config"

# The container runs as UID/GID 10001. On a new install, fix mount ownership so SQLite
# does not fail with "unable to open database file" (metrics.db / auth.db).
fix_mount_ownership() {
  local target
  # Change only bind-mount directories. Do not chown large directories such as images/.
  for target in "$ROOT/data" "$ROOT/config"; do
    if [[ ! -e "$target" ]]; then
      continue
    fi
    local owner
    owner="$(stat -c '%u:%g' "$target" 2>/dev/null || stat -f '%u:%g' "$target" 2>/dev/null || echo "")"
    if [[ "$owner" == "10001:10001" ]]; then
      continue
    fi
    echo "==> Fixing ownership: $target → 10001:10001 (current $owner)"
    if [[ "$(id -u)" -eq 0 ]]; then
      chown -R 10001:10001 "$target" || true
    elif command -v sudo >/dev/null 2>&1; then
      if ! sudo chown -R 10001:10001 "$target"; then
        echo "Warning: could not set $target to 10001:10001. The container may be unable to write SQLite." >&2
        echo "Run this manually: sudo chown -R 10001:10001 \"$ROOT/data\" \"$ROOT/config\"" >&2
      fi
    else
      echo "Warning: sudo is not available, so $target ownership was not fixed." >&2
      echo "Run this manually: sudo chown -R 10001:10001 \"$ROOT/data\" \"$ROOT/config\"" >&2
    fi
  done
}
fix_mount_ownership

FORCE_LOAD=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --load|--force-load) FORCE_LOAD=1; shift ;;
    -h|--help)
      cat <<EOF
Usage: ./start.sh [--load]

  (default) Start the container only. If a local image already exists, never
            docker load. That avoids overwriting the image just imported by an
            upgrade with a stale images/*.tar.gz from the install directory.
  --load   Force a re-import from images/ in this directory, then start.

On first install (no local image yet), the image is imported from images/ once.
To upgrade, use: ./update-server.sh --from <new package directory>
EOF
      exit 0
      ;;
    *) echo "Unknown option: $1 (supported: --load)" >&2; exit 1 ;;
  esac
done

host_arch_suffix() {
  case "$(uname -m)" in
    x86_64|amd64) echo "linux-amd64" ;;
    aarch64|arm64) echo "linux-arm64" ;;
    *) echo "linux-amd64" ;;
  esac
}

pick_offline_image() {
  local dir="$1"
  local ver
  ver="$(tr -d '[:space:]' < "$dir/VERSION" 2>/dev/null || echo "")"
  local suffix
  suffix="$(host_arch_suffix)"
  if [[ -z "$ver" ]]; then
    return 1
  fi
  if [[ -f "$dir/images/jf-monitor-${ver}-${suffix}.tar.gz" ]]; then
    echo "$dir/images/jf-monitor-${ver}-${suffix}.tar.gz"
    return 0
  fi
  if [[ -f "$dir/images/jf-monitor-${ver}-local.tar.gz" ]]; then
    echo "$dir/images/jf-monitor-${ver}-local.tar.gz"
    return 0
  fi
  echo "No offline image matches VERSION=${ver} (expected images/jf-monitor-${ver}-${suffix}.tar.gz)." >&2
  echo "Current images/ contents:" >&2
  ls -la "$dir/images/" >&2 || true
  return 1
}

IMAGE="${JF_MONITOR_IMAGE:-jf-monitor:latest}"

if [[ "$FORCE_LOAD" -eq 1 ]]; then
  if img="$(pick_offline_image "$ROOT")"; then
    echo "==> Force-loading offline image ($(host_arch_suffix)): $img"
    docker load < "$img"
  else
    exit 1
  fi
elif ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  if img="$(pick_offline_image "$ROOT")"; then
    echo "==> First-time import of offline image ($(host_arch_suffix)): $img"
    docker load < "$img"
  else
    echo "Local image $IMAGE was not found, and images/ has no usable offline package." >&2
    echo "To upgrade, use: ./update-server.sh --from <new version directory>" >&2
    exit 1
  fi
fi

docker compose up -d
echo ""
# Use the published port mapping (covers an old .env that still sets 8080, and the default of 18080)
UI_PORT=""
for cport in 18080 8080; do
  UI_PORT="$(docker compose port jf-monitor "$cport" 2>/dev/null | awk -F: '{print $NF}' | tr -d '[:space:]' || true)"
  [[ -n "$UI_PORT" ]] && break
done
UI_PORT="${UI_PORT:-${JF_MONITOR_PORT:-18080}}"
echo "JF Monitor → http://localhost:${UI_PORT}"
echo "Configure Artifactory nodes on the Settings page in the browser."
echo "Stop: ./stop.sh"
