#!/usr/bin/env bash
# Build install artifacts in this directory (Server offline image + Agent binaries + dist/ package)
# Requires the full source repository (this directory is release/ inside the repo).
#
# Usage:
#   VERSION=1.0.0 ./build.sh
#   PLATFORMS=linux/amd64 VERSION=1.0.0 ./build.sh
#   DOCKER_REGISTRY_MIRROR=https://docker.m.daocloud.io VERSION=1.0.0 ./build.sh
#
# Archive output: ./dist/jf-monitor-<VERSION>-release.tar.gz
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

find_source_root() {
  if [[ -n "${JF_MONITOR_SOURCE:-}" && -x "${JF_MONITOR_SOURCE}/scripts/build-release.sh" ]]; then
    echo "$JF_MONITOR_SOURCE"
    return 0
  fi
  # Dev repository: the parent of release/
  if [[ -x "$HERE/../scripts/build-release.sh" ]]; then
    echo "$(cd "$HERE/.." && pwd)"
    return 0
  fi
  return 1
}

if ! ROOT="$(find_source_root)"; then
  echo "Source tree not found. Cannot build." >&2
  echo "" >&2
  echo "  This script needs the full repository (Dockerfile, backend/, frontend/, agent/, scripts/)." >&2
  echo "  If you already unpacked an official install package (with images/ and agent/bin/), run ./start.sh. No build is required." >&2
  echo "  To build from source, run this script from release/ in the repository, or set:" >&2
  echo "    JF_MONITOR_SOURCE=/path/to/jfrog_monitor VERSION=1.0.0 ./build.sh" >&2
  exit 1
fi

if [[ -z "${VERSION:-}" && -f "$HERE/VERSION" ]]; then
  VERSION="$(tr -d '[:space:]' < "$HERE/VERSION")"
fi
VERSION="${VERSION:-$(date +%Y%m%d)}"
export VERSION

# tar.gz and RELEASES.md from this build are written to release/dist/
export DIST="${DIST:-$HERE/dist}"
mkdir -p "$DIST"

echo "==> Source root: $ROOT"
echo "==> VERSION=$VERSION"
echo "==> PLATFORMS=${PLATFORMS:-linux/amd64,linux/arm64}"
echo "==> Archive directory: $DIST"
exec "$ROOT/scripts/build-release.sh"
