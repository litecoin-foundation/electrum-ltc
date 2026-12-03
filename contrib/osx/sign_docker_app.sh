#!/usr/bin/env bash
# Sign a Docker-built app in place. Run on macOS.
set -euo pipefail

if [ "$#" -ne 1 ]; then
    echo "Usage: CODESIGN_CERT='Developer ID Application: ...' $0 /path/to/Electrum.app" >&2
    exit 2
fi
if [ -z "${CODESIGN_CERT:-}" ]; then
    echo "Set CODESIGN_CERT to the signing identity, or '-' for ad-hoc signing." >&2
    exit 1
fi
APP="$1"
if [ ! -d "$APP" ] || [ ! -f "$APP/Contents/Info.plist" ] || [ ! -f "$APP/Contents/MacOS/Electrum" ]; then
    echo "Docker-built application bundle not found: $APP" >&2
    exit 1
fi
APP="$(cd "$APP" && pwd)"
CONTRIB_OSX="$(cd "$(dirname "$0")" && pwd)"
TIMESTAMP_FLAG=--timestamp
if [ "$CODESIGN_CERT" = - ]; then
    TIMESTAMP_FLAG=--timestamp=none
fi

find "$APP" -type f -print0 |
while IFS= read -r -d '' binary; do
    # Sign main executables through their containing bundles below.
    if [[ "$binary" = "$APP/Contents/MacOS/Electrum" ]]; then
        continue
    fi
    if [[ "$binary" = *.framework/* ]]; then
        framework="${binary%.framework/*}.framework"
        framework_name="${framework##*/}"
        if [[ "${binary##*/}" = "${framework_name%.framework}" ]]; then
            continue
        fi
    fi
    if file -b "$binary" | grep -Eq 'Mach-O.*(executable|dynamically linked shared library|bundle)'; then
        codesign --force "$TIMESTAMP_FLAG" --options runtime \
            --entitlements "$CONTRIB_OSX/entitlements.plist" \
            --sign "$CODESIGN_CERT" "$binary"
    fi
done

find "$APP" -depth -type d -name '*.framework' -print0 |
while IFS= read -r -d '' framework; do
    codesign --force "$TIMESTAMP_FLAG" --sign "$CODESIGN_CERT" "$framework"
done

codesign --force "$TIMESTAMP_FLAG" --options runtime \
    --entitlements "$CONTRIB_OSX/entitlements.plist" \
    --sign "$CODESIGN_CERT" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
