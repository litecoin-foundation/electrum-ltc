#!/usr/bin/env bash
# Build release binaries from macOS or Linux.
set -euo pipefail

case "${1:-}" in
    linux|windows|macos) TARGET="$1" ;;
    *) echo "Usage: $0 linux|windows|macos [--check]" >&2; exit 2 ;;
esac
if [ "$#" -gt 2 ] || { [ "$#" -eq 2 ] && [ "$2" != --check ]; }; then
    echo "Usage: $0 linux|windows|macos [--check]" >&2
    exit 2
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$HERE/.." && pwd)"
export ELECBUILD_COMMIT="$(git -C "$PROJECT_ROOT" rev-parse "${ELECBUILD_COMMIT:-HEAD}^{commit}")"
OUTPUT="${RELEASE_OUTPUT_DIR:-$PROJECT_ROOT/dist/release}"
mkdir -p "$OUTPUT/logs"
OUTPUT="$(cd "$OUTPUT" && pwd)"

if [ "$TARGET" = macos ]; then
    if [ "$#" -ne 1 ]; then
        echo '--check is only supported for the Linux/Windows controller.' >&2
        exit 2
    fi
    export MACOS_OUTPUT_DIR="${MACOS_OUTPUT_DIR:-$OUTPUT/macos}"
    "$HERE/osx/docker/build.sh" 2>&1 | tee "$OUTPUT/logs/macos.log"
    exit
fi

mkdir -p /var/tmp/electrum_build
LOG_NAME="$TARGET"
if [ "${2:-}" = --check ]; then
    LOG_NAME="$TARGET-check"
fi
docker build --platform linux/amd64 -t electrum-ltc-release-builder "$HERE/release"
docker run --rm --platform linux/amd64 \
    --mount "type=bind,src=$PROJECT_ROOT,dst=/source,readonly" \
    --mount type=bind,src=/var/tmp/electrum_build,dst=/var/tmp/electrum_build \
    --mount type=bind,src=/var/run/docker.sock,dst=/var/run/docker.sock \
    --mount "type=bind,src=$OUTPUT,dst=/out" \
    -e "ELECBUILD_COMMIT=$ELECBUILD_COMMIT" -e "ELECBUILD_NOCACHE=${ELECBUILD_NOCACHE:-}" \
    -e DOCKER_DEFAULT_PLATFORM=linux/amd64 \
    electrum-ltc-release-builder "$@" 2>&1 | tee "$OUTPUT/logs/$LOG_NAME.log"
