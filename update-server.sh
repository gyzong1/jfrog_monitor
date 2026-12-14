#!/usr/bin/env bash
# Upgrade the Server (keep config/ and data/; replace the image only)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi

if [[ -z "${JF_MONITOR_IMAGE:-}" && -f VERSION ]]; then
  export JF_MONITOR_IMAGE="jf-monitor:$(tr -d '[:space:]' < VERSION)"
fi

VERSION="$(tr -d '[:space:]' < VERSION 2>/dev/null || echo unknown)"
TARGET_IMAGE="${JF_MONITOR_IMAGE:-jf-monitor:${VERSION}}"

host_arch_suffix() {
  case "$(uname -m)" in
    x86_64|amd64) echo "linux-amd64" ;;
    aarch64|arm64) echo "linux-arm64" ;;
    *) echo "linux-amd64" ;;
  esac
}

# Accept only an offline package that matches VERSION. Do not fall back to an older image.
pick_offline_image() {
  local dir="$1"
  local ver="${2:-}"
  local suffix
  suffix="$(host_arch_suffix)"
  if [[ -z "$ver" && -f "$dir/VERSION" ]]; then
    ver="$(tr -d '[:space:]' < "$dir/VERSION")"
  fi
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
  echo "Current images/:" >&2
  ls -la "$dir/images/" >&2 || true
  return 1
}

# First line of the package EDITION file (unified releases use artifactory; older packages may be internal / xray)
read_edition_id() {
  local dir="$1"
  if [[ -f "$dir/EDITION" ]]; then
    head -n 1 "$dir/EDITION" | tr -d '[:space:]'
    return 0
  fi
  # Older packages: when EDITION is missing, infer it from the VERSION suffix
  local ver
  ver="$(tr -d '[:space:]' < "$dir/VERSION" 2>/dev/null || echo "")"
  case "$ver" in
    *-internal) echo "internal" ;;
    *-xray) echo "xray" ;;
    *) echo "artifactory" ;;
  esac
}

# A unified release can replace historical artifactory / internal / xray editions
edition_compatible() {
  local cur="$1"
  local new="$2"
  [[ "$cur" == "$new" ]] && return 0
  if [[ "$new" == "artifactory" ]]; then
    case "$cur" in
      artifactory|internal|xray|"") return 0 ;;
    esac
  fi
  return 1
}

usage() {
  cat <<EOF
Usage: ./update-server.sh [options]

Upgrade JF Monitor Server to the version in release/VERSION (default ${VERSION}).
config/ and data/ are kept. Node settings, dashboards, and metric history are unchanged.
A unified install package can upgrade older editions (artifactory / internal / xray). Support Bundle is controlled by a config flag.

Options:
  --from PATH      Import from a new version directory (load the image for this host architecture and sync default dashboards)
  --from-online    Use the package already downloaded by the UI online update (reads data/updates/pending.json)
  -h, --help       Show this help

Examples:
  ./update-server.sh
  ./update-server.sh --from ../jf-monitor-1.2.0-release
  ./update-server.sh --from-online
EOF
}

resolve_online_from() {
  local pending="$ROOT/data/updates/pending.json"
  if [[ ! -f "$pending" ]]; then
    echo "$pending was not found. Download an update package from Online update in the Web UI first." >&2
    return 1
  fi
  local rel extract
  rel="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("relative_dir") or "")' "$pending" 2>/dev/null || true)"
  extract="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("extract_dir") or "")' "$pending" 2>/dev/null || true)"
  if [[ -n "$rel" && -d "$ROOT/data/updates/$rel" ]]; then
    echo "$ROOT/data/updates/$rel"
    return 0
  fi
  if [[ -n "$extract" && -d "$extract" ]]; then
    echo "$extract"
    return 0
  fi
  echo "pending.json is invalid, or the directory does not exist." >&2
  return 1
}

FROM_DIR=""
FROM_ONLINE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) FROM_DIR="$2"; shift 2 ;;
    --from-online) FROM_ONLINE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "$FROM_ONLINE" -eq 1 ]]; then
  FROM_DIR="$(resolve_online_from)"
fi

if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
  echo "Install Docker and start it first." >&2
  exit 1
fi

if [[ -n "$FROM_DIR" ]]; then
  FROM_DIR="$(cd "$FROM_DIR" && pwd)"
  cur_ed="$(read_edition_id "$ROOT")"
  new_ed="$(read_edition_id "$FROM_DIR")"
  if [[ -n "$cur_ed" && -n "$new_ed" ]] && ! edition_compatible "$cur_ed" "$new_ed"; then
    echo "Error: edition mismatch; refusing to upgrade (current=${cur_ed}, new package=${new_ed})." >&2
    echo "Use a unified install package (*-release.tar.gz)." >&2
    exit 1
  fi
  if [[ -n "$cur_ed" && -n "$new_ed" && "$cur_ed" != "$new_ed" ]]; then
    echo "Note: upgrading from historical edition ${cur_ed} to the unified release (Support Bundle is controlled by config features.support_bundle and is off by default)"
  fi
  if [[ -f "$FROM_DIR/VERSION" ]]; then
    VERSION="$(tr -d '[:space:]' < "$FROM_DIR/VERSION")"
    cp "$FROM_DIR/VERSION" "$ROOT/VERSION"
  fi
  # Offline upgrade: follow the package with local jf-monitor:<VERSION>. Keep JF_MONITOR_IMAGE only when it contains a registry path (a /).
  if [[ -z "${JF_MONITOR_IMAGE:-}" || "$JF_MONITOR_IMAGE" != *"/"* ]]; then
    TARGET_IMAGE="jf-monitor:${VERSION}"
  else
    TARGET_IMAGE="$JF_MONITOR_IMAGE"
  fi
  if img="$(pick_offline_image "$FROM_DIR" "$VERSION")"; then
    echo "==> Loading offline image ($(host_arch_suffix)): $img"
    docker load < "$img"
  else
    echo "Error: no offline image matching VERSION=$VERSION in $FROM_DIR/images/; refusing to upgrade" >&2
    exit 1
  fi
  # The new package images/ must be copied into the install directory. Otherwise the next start.sh --load (or an accidental load) restores the old tar.
  echo "==> Syncing offline image files → $ROOT/images/"
  mkdir -p "$ROOT/images"
  shopt -s nullglob
  for f in "$FROM_DIR/images"/jf-monitor-*.tar.gz; do
    cp -f "$f" "$ROOT/images/"
  done
  shopt -u nullglob
  # Sync start/stop/upgrade scripts, compose, and EDITION
  # Do not overwrite this script while it is running. Bash would keep reading the file and report a syntax error.
  for s in start.sh stop.sh version.sh docker-compose.yml EDITION UPDATE_META.json; do
    if [[ -f "$FROM_DIR/$s" ]]; then
      cp -f "$FROM_DIR/$s" "$ROOT/$s"
      [[ "$s" == *.sh ]] && chmod +x "$ROOT/$s"
    fi
  done
  if [[ -f "$FROM_DIR/update-server.sh" ]]; then
    cp -f "$FROM_DIR/update-server.sh" "$ROOT/update-server.sh.new"
    chmod +x "$ROOT/update-server.sh.new"
  fi
  # If an older install still has JF_MONITOR_PORT=8080, update it to match the new compose default of 18080
  if [[ -f "$ROOT/.env" ]] && grep -qE '^[[:space:]]*JF_MONITOR_PORT=8080[[:space:]]*$' "$ROOT/.env"; then
    echo "==> Updating JF_MONITOR_PORT in .env from 8080 → 18080"
    if [[ "$(uname -s)" == "Darwin" ]]; then
      sed -i '' 's/^[[:space:]]*JF_MONITOR_PORT=8080[[:space:]]*$/JF_MONITOR_PORT=18080/' "$ROOT/.env"
    else
      sed -i 's/^[[:space:]]*JF_MONITOR_PORT=8080[[:space:]]*$/JF_MONITOR_PORT=18080/' "$ROOT/.env"
    fi
    # Used by later echo output and compose in this script
    export JF_MONITOR_PORT=18080
  fi
  if [[ -d "$FROM_DIR/config/dashboards" ]]; then
    echo "==> Syncing default dashboards (keeping custom-*.yaml)..."
    mkdir -p "$ROOT/config/dashboards"
    for f in "$FROM_DIR/config/dashboards/"*.yaml; do
      [[ -f "$f" ]] || continue
      base="$(basename "$f")"
      [[ "$base" == custom-* ]] && continue
      cp "$f" "$ROOT/config/dashboards/$base"
    done
    # Remove default dashboards that are not in the new package
    shopt -s nullglob
    for f in "$ROOT/config/dashboards/"*.yaml; do
      base="$(basename "$f")"
      [[ "$base" == custom-* ]] && continue
      [[ -f "$FROM_DIR/config/dashboards/$base" ]] || rm -f "$f"
    done
    shopt -u nullglob
  fi
fi

export JF_MONITOR_IMAGE="$TARGET_IMAGE"
echo "==> Upgrading Server → $TARGET_IMAGE"

if [[ -z "$FROM_DIR" ]]; then
  if img="$(pick_offline_image "$ROOT" "$VERSION")"; then
    echo "==> Loading offline image ($(host_arch_suffix)): $img"
    docker load < "$img"
  else
    echo "Warning: offline image package not found; using existing image $TARGET_IMAGE" >&2
  fi
fi

# Online registry: try to pull when JF_MONITOR_IMAGE is set explicitly
if [[ "$JF_MONITOR_IMAGE" == *"/"* ]]; then
  echo "==> Pulling image..."
  docker compose pull || true
fi

docker compose up -d --force-recreate --remove-orphans
echo ""

# Use the published port mapping (avoids an older script default of 8080, or a mismatch between .env and compose)
publish_port() {
  local p=""
  # The Compose service name is usually jf-monitor. The container listens on 18080 (older images use 8080).
  for cport in 18080 8080; do
    p="$(docker compose port jf-monitor "$cport" 2>/dev/null | awk -F: '{print $NF}' | tr -d '[:space:]' || true)"
    [[ -n "$p" ]] && break
  done
  if [[ -z "$p" ]]; then
    p="${JF_MONITOR_PORT:-18080}"
  fi
  echo "$p"
}
UI_PORT="$(publish_port)"
echo "Upgrade complete → http://localhost:${UI_PORT}"
echo "Current version: $(tr -d '[:space:]' < VERSION 2>/dev/null || echo unknown)"
echo "Image: $JF_MONITOR_IMAGE"
docker compose ps

# Write the install baseline so the UI can detect a same-version republish (published_at / sha256)
stamp_installed_meta() {
  local pending="$ROOT/data/updates/pending.json"
  local pkg_meta=""
  local ver sha pub
  ver="$(tr -d '[:space:]' < "$ROOT/VERSION" 2>/dev/null || echo "")"
  sha=""
  pub=""
  if [[ -n "${FROM_DIR:-}" && -f "$FROM_DIR/UPDATE_META.json" ]]; then
    pkg_meta="$FROM_DIR/UPDATE_META.json"
  elif [[ -f "$ROOT/UPDATE_META.json" ]]; then
    pkg_meta="$ROOT/UPDATE_META.json"
  fi
  if [[ -f "$pending" ]]; then
    sha="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sha256") or "")' "$pending" 2>/dev/null || true)"
    pub="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("published_at") or "")' "$pending" 2>/dev/null || true)"
    local pver
    pver="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version") or "")' "$pending" 2>/dev/null || true)"
    [[ -n "$pver" ]] && ver="$pver"
  fi
  if [[ -n "$pkg_meta" ]]; then
    [[ -z "$pub" ]] && pub="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("published_at") or "")' "$pkg_meta" 2>/dev/null || true)"
    [[ -z "$sha" ]] && sha="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sha256") or "")' "$pkg_meta" 2>/dev/null || true)"
    local mver
    mver="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version") or "")' "$pkg_meta" 2>/dev/null || true)"
    [[ -n "$mver" ]] && ver="$mver"
  fi
  [[ -z "$ver" ]] && return 0
  mkdir -p "$ROOT/data/updates"
  if [[ -n "$pkg_meta" ]]; then
    cp -f "$pkg_meta" "$ROOT/UPDATE_META.json" 2>/dev/null || true
  fi
  python3 - "$ROOT/data/updates/installed.json" "$ver" "$sha" "$pub" <<'PY'
import json, sys, time
path, ver, sha, pub = sys.argv[1], sys.argv[2], sys.argv[3] or None, sys.argv[4] or None
payload = {
    "version": ver.lstrip("v"),
    "sha256": sha or None,
    "published_at": pub or None,
    "installed_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
}
with open(path, "w", encoding="utf-8") as fh:
    json.dump(payload, fh, ensure_ascii=False, indent=2)
    fh.write("\n")
print(f"==> Wrote install baseline {path} (version={payload['version']}, published_at={payload['published_at']})")
PY
}
stamp_installed_meta || true

# Replace this script last, so the next upgrade uses the new copy
if [[ -f "$ROOT/update-server.sh.new" ]]; then
  mv -f "$ROOT/update-server.sh.new" "$ROOT/update-server.sh"
fi
