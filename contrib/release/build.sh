#!/usr/bin/env bash
set -euo pipefail

TARGET="$1"
cd /var/tmp/electrum_build
MARKER="$(mktemp .mount-check.XXXXXX)"
printf 'shared-path-ok\n' > "$MARKER"
trap 'rm -f "/var/tmp/electrum_build/$MARKER"' EXIT
docker run --rm --entrypoint cat \
    --mount type=bind,src=/var/tmp/electrum_build,dst=/var/tmp/electrum_build \
    electrum-ltc-release-builder "/var/tmp/electrum_build/$MARKER" | grep -qx shared-path-ok
rm "$MARKER"

git config --global --add safe.directory /source
mkdir -p /workspace
git clone --no-hardlinks --no-tags /source /workspace/electrum-ltc
cd /workspace/electrum-ltc
git checkout --detach "$ELECBUILD_COMMIT"
VERSION="$(python3 contrib/print_electrum_version.py)"
# git describe controls filenames; label only this disposable checkout.
git tag "$VERSION" "$ELECBUILD_COMMIT"

if [ "${2:-}" = --check ]; then
    docker version
    printf 'Source: %s\nVersion: %s\nShared Docker mount: OK\n' "$ELECBUILD_COMMIT" "$VERSION"
    exit
fi

case "$TARGET" in
    linux)
        ./contrib/build-linux/appimage/build.sh
        OMIT_UNCLEAN_FILES=0 ./contrib/build-linux/sdist/build.sh
        OMIT_UNCLEAN_FILES=1 ./contrib/build-linux/sdist/build.sh
        DEST=/out/linux
        mkdir -p "$DEST"
        cp "dist/electrum-$VERSION-x86_64.AppImage" \
            "dist/Electrum-$VERSION.tar.gz" "dist/Electrum-sourceonly-$VERSION.tar.gz" "$DEST/"
        ;;
    windows)
        ./contrib/build-wine/build.sh
        DEST=/out/windows-unsigned
        mkdir -p "$DEST"
        cp "contrib/build-wine/dist/electrum-$VERSION.exe" \
            "contrib/build-wine/dist/electrum-$VERSION-portable.exe" \
            "contrib/build-wine/dist/electrum-$VERSION-setup.exe" "$DEST/"
        ;;
    *) echo "Unknown target: $TARGET" >&2; exit 2 ;;
esac
{
    printf 'application_commit=%s\nversion=%s\n' "$ELECBUILD_COMMIT" "$VERSION"
    sha256sum /recipe/*
} > "$DEST/build-info.txt"
cd "$DEST"
shopt -s nullglob
sha256sum ./*.AppImage ./*.tar.gz ./*.exe > SHA256SUMS
