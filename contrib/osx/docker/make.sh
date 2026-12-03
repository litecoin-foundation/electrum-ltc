#!/usr/bin/env bash
set -eo pipefail

HERE=/recipe
mkdir -p /build/sdk /build/native
echo "$MACOS_SDK_SHA256  /sdk.tar" | sha256sum -c -
bsdtar -xf /sdk.tar -C /build/sdk --no-same-owner
export SDKROOT="$(dirname "$(find /build/sdk -name SDKSettings.json -print -quit)")"
if [ ! -f "$SDKROOT/usr/include/stdlib.h" ] || [ ! -f "$SDKROOT/usr/include/c++/v1/concepts" ]; then
    echo 'The SDK archive must include C headers and C++20 libc++ headers (including <concepts>).' >&2
    exit 1
fi

git config --global --add safe.directory /source
git clone --no-hardlinks /source /build/electrum
cd /build/electrum
git checkout --detach "$ELECBUILD_COMMIT"
git submodule update --init --recursive
./contrib/locale/build_cleanlocale.sh

bash "$HERE/prepare.sh"
export PATH="/build/venv/bin:$PATH"

cat > /build/cc <<'EOF'
#!/bin/sh
exec clang-19 --target=x86_64-apple-macos11 -isysroot "$SDKROOT" -fuse-ld=lld \
    -Wno-unused-command-line-argument -Wl,-headerpad_max_install_names "$@"
EOF
cat > /build/cxx <<'EOF'
#!/bin/sh
exec clang++-19 --target=x86_64-apple-macos11 -isysroot "$SDKROOT" -fuse-ld=lld \
    -stdlib=libc++ -nostdinc++ -isystem "$SDKROOT/usr/include/c++/v1" \
    -Wno-unused-command-line-argument -Wl,-headerpad_max_install_names "$@"
EOF
chmod +x /build/cc /build/cxx
export CC=/build/cc CXX=/build/cxx
export AR=llvm-ar-19 RANLIB=llvm-ranlib-19 NM=llvm-nm-19 LD=ld64.lld-19
export CFLAGS='-O2 -g0 -ffile-prefix-map=/build=.'
export CXXFLAGS="$CFLAGS"
export BUILD_TYPE=darwin GCC_TRIPLET_HOST=x86_64-apple-darwin20.1
export GCC_STRIP_BINARIES=0 DLL_TARGET_DIR=/build/native

./contrib/make_libsecp256k1.sh
./contrib/make_libusb.sh
CMAKE_TOOLCHAIN_FILE="$HERE/darwin.cmake" ./contrib/make_zxing.sh

VERSION="$(python3 contrib/print_electrum_version.py)"
APP=/build/Electrum.app
python3 "$HERE/assemble.py" --python-pkg /cache/python-3.12.10-macos11.pkg \
    --wheelhouse /build/wheels --source /build/electrum --output "$APP" --version "$VERSION"
RUNTIME="$APP/Contents/Frameworks/Python.framework/Versions/3.12"
SITE_PACKAGES="$RUNTIME/lib/python3.12/site-packages"
cp /build/native/libsecp256k1.*.dylib "$SITE_PACKAGES/electrum_ecc/"
cp /build/native/libusb-1.0*.dylib "$SITE_PACKAGES/usb1/libusb-1.0.dylib"
cp /build/native/libZXing.dylib "$APP/Contents/Resources/app/electrum/"

# scrypt's bundled OpenSSL 1.1.1w requires macOS 12.
# Rebuild it for macOS 11.
OPENSSL_ARCHIVE=/cache/openssl-1.1.1w.tar.gz
if [ ! -f "$OPENSSL_ARCHIVE" ]; then
    wget -O "$OPENSSL_ARCHIVE" \
        https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1w/openssl-1.1.1w.tar.gz
fi
echo "cf3098950cb4d853ad95c0841f1f9c6d3dc102dccfcacd521d93925208b76ac8  $OPENSSL_ARCHIVE" | sha256sum -c -
mkdir /build/openssl
bsdtar -xf "$OPENSSL_ARCHIVE" -C /build/openssl --strip-components=1
(
    cd /build/openssl
    ./Configure darwin64-x86_64-cc shared no-tests --prefix=/build/openssl-install
    make --jobs="$(nproc)" build_libs
)
cp /build/openssl/libcrypto.1.1.dylib "$SITE_PACKAGES/scrypt/.dylibs/"

"$CC" "$HERE/launcher.c" -I "$RUNTIME/include/python3.12" \
    -F "$APP/Contents/Frameworks" -framework Python \
    -o "$APP/Contents/MacOS/Electrum"
find "$APP" -type d -name _CodeSignature -prune -exec rm -rf '{}' +
python3 "$HERE/relocate.py" "$APP"

# Keep build metadata outside the app.
{
    printf 'application_commit=%s\nsdk_sha256=%s\n' "$ELECBUILD_COMMIT" "$MACOS_SDK_SHA256"
    sha256sum "$HERE"/* /cache/python-3.12.10-macos11.pkg
    dpkg-query -W -f='${Package}=${Version}\n'
} > /out/build-info.txt

find "$APP" -type f -exec chmod 644 '{}' +
find "$APP" -type d -exec chmod 755 '{}' +
chmod 755 "$APP/Contents/MacOS/Electrum"
find "$APP" -exec touch -h -d "@$SOURCE_DATE_EPOCH" '{}' +
ARCHIVE="electrum-$VERSION-macos-x86_64.tar.gz"
tar --sort=name --format=posix --pax-option=delete=atime,delete=ctime \
    --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner \
    -C /build -cf - Electrum.app | gzip -n > "/out/$ARCHIVE"
cp -a "$APP" /out/
cd /out
sha256sum "$ARCHIVE" > SHA256SUMS
