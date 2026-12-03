# macOS binaries

These binaries should be reproducible. Compare unsigned archives before signing.

- Minimum target system: x86_64, macOS 11 or newer.
- Apple Silicon requires Rosetta to run the Intel app.

Run the commands below from the repository root on macOS or Linux.

1. Install Docker. On macOS, use Docker Desktop.

    See [contrib/docker_notes.md](../../docker_notes.md).

2. Supply the Xcode 15.0 SDK archive, including the C++20 libc++ headers:

    ```bash
    export MACOS_SDK_ARCHIVE=/path/to/Xcode-15.0-15A240d-extracted-SDK-with-libcxx-headers.tar.gz
    export MACOS_SDK_SHA256=c0c2e7bb92c1fee0c4e9f3a485e4530786732d6c6dd9e9f418c282aa6892f55d
    ```

3. Select a committed source revision and build:

    ```bash
    export ELECBUILD_COMMIT="$(git rev-parse HEAD)"
    ./contrib/build-release.sh macos
    ```

    Application source and submodules come from that commit. The Docker recipe
    comes from the working tree. The output directory must be empty.

4. Outputs are in `dist/release/macos/`:

    - `Electrum.app`
    - `electrum-4.8.3-macos-x86_64.tar.gz`
    - `SHA256SUMS`
    - `build-info.txt`

    Set `RELEASE_OUTPUT_DIR` to change the output root. The build log is saved in
    `dist/release/logs/macos.log`.

## Verify reproducibility

Check the archive checksum, then repeat the build in a fresh output directory:

```bash
(cd dist/release/macos && shasum -a 256 -c SHA256SUMS)
RELEASE_OUTPUT_DIR="$PWD/dist/release-b" ./contrib/build-release.sh macos
cmp dist/release/macos/electrum-4.8.3-macos-x86_64.tar.gz \
    dist/release-b/macos/electrum-4.8.3-macos-x86_64.tar.gz
cmp dist/release/macos/build-info.txt dist/release-b/macos/build-info.txt
```

Use the same commit, Docker recipe and SDK for an independent builder comparison.
`build-info.txt` records the input hashes and Linux package versions.

## Code signing

Run these steps on macOS after comparing unsigned archives. Import your
**Developer ID Application** identity into Keychain Access if needed. Use
`security find-identity -v -p codesigning` to find its name.

Sign a copy of the Docker-built app and package it in a signed DMG.

```bash
export CODESIGN_CERT='Developer ID Application: YOUR NAME (TEAMID)'
NOTARY_PROFILE=electrum-ltc-release
RELEASE_DIR="${RELEASE_OUTPUT_DIR:-$PWD/dist/release}"
UNSIGNED_APP="${MACOS_OUTPUT_DIR:-$RELEASE_DIR/macos}/Electrum.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$UNSIGNED_APP/Contents/Info.plist")"
SIGNING_DIR="$RELEASE_DIR/macos-signing"
APP="$SIGNING_DIR/dmg-root/Electrum.app"
DMG="$SIGNING_DIR/electrum-$VERSION.dmg"

mkdir -p "$SIGNING_DIR"
mkdir "$SIGNING_DIR/dmg-root"
ditto "$UNSIGNED_APP" "$APP"
./contrib/osx/sign_docker_app.sh "$APP"
hdiutil create -fs HFS+ -volname Electrum -srcfolder "$SIGNING_DIR/dmg-root" "$DMG"
codesign --timestamp --sign "$CODESIGN_CERT" "$DMG"
```

## Notarization

Set up a `notarytool` keychain profile once and enter the app-specific password
at the prompt. You can also set `NOTARY_PROFILE` to an existing profile name.

```bash
xcrun notarytool store-credentials "$NOTARY_PROFILE" \
    --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
```

Submit the signed DMG.

```bash
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
```

After Apple reports **Accepted**, staple and verify the DMG.

```bash
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
codesign --verify --verbose=2 "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
```

Open the finished DMG and launch its app before release. Keep the unsigned
archive for reproducibility checks.
