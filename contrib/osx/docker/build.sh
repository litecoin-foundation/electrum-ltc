#!/usr/bin/env bash
# Build macOS binaries in Docker.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$HERE/../../.." && pwd)"
: "${MACOS_SDK_ARCHIVE:?Set MACOS_SDK_ARCHIVE to your Litecoin Core SDK archive}"
SDK_ARCHIVE="$(cd "$(dirname "$MACOS_SDK_ARCHIVE")" && pwd)/$(basename "$MACOS_SDK_ARCHIVE")"
test -f "$SDK_ARCHIVE"
SDK_HASH="$(shasum -a 256 "$SDK_ARCHIVE" | cut -d ' ' -f 1)"
if [ -n "${MACOS_SDK_SHA256:-}" ] && [ "$MACOS_SDK_SHA256" != "$SDK_HASH" ]; then
    echo "SDK checksum does not match MACOS_SDK_SHA256" >&2
    exit 1
fi

COMMIT="$(git -C "$PROJECT_ROOT" rev-parse "${ELECBUILD_COMMIT:-HEAD}^{commit}")"
OUTPUT="${MACOS_OUTPUT_DIR:-$PROJECT_ROOT/dist/macos-docker}"
CACHE="${MACOS_CACHE_DIR:-$PROJECT_ROOT/contrib/osx/.cache/docker}"
mkdir -p "$OUTPUT" "$CACHE"
OUTPUT="$(cd "$OUTPUT" && pwd)"
CACHE="$(cd "$CACHE" && pwd)"
if [ -n "$(ls -A "$OUTPUT")" ]; then
    echo 'Use an empty MACOS_OUTPUT_DIR to avoid overwriting or merging previous artifacts.' >&2
    exit 1
fi
printf 'Application commit: %s\nSDK SHA256: %s\n' "$COMMIT" "$SDK_HASH"

docker build --platform linux/amd64 \
    -t electrum-ltc-macos-builder "$HERE"
docker run --rm --platform linux/amd64 \
    --mount "type=bind,src=$PROJECT_ROOT,dst=/source,readonly" \
    --mount "type=bind,src=$SDK_ARCHIVE,dst=/sdk.tar,readonly" \
    --mount "type=bind,src=$CACHE,dst=/cache" \
    --mount "type=bind,src=$OUTPUT,dst=/out" \
    -e "ELECBUILD_COMMIT=$COMMIT" -e "MACOS_SDK_SHA256=$SDK_HASH" \
    electrum-ltc-macos-builder \
    bash /recipe/make.sh
