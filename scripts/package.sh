#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

: "${OIL_SPOTLIGHT_RELEASE_CERTIFICATE:?Set the SHA-1 fingerprint of the self-signed release certificate}"
[[ "$OIL_SPOTLIGHT_RELEASE_CERTIFICATE" =~ ^[[:xdigit:]]{40}$ ]] || { printf '%s\n' 'Invalid release certificate fingerprint.' >&2; exit 1; }

APP_PATH="$PROJECT_DIR/build/Oil Spotlight.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
RELEASE_PARENT="$PROJECT_DIR/build/releases"
RELEASE_DIR="$RELEASE_PARENT/$VERSION"
[[ "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || exit 1
if [[ -e "$RELEASE_DIR" ]]; then
    printf 'Release artifacts already exist: %s\n' "$RELEASE_DIR" >&2
    exit 1
fi
mkdir -p "$RELEASE_PARENT"
stage="$(mktemp -d "$RELEASE_PARENT/.stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ARCHIVE_PATH="$stage/oil-spotlight-$VERSION.zip"
REQUIREMENT="identifier \"com.oiloil.find\" and certificate leaf = H\"$OIL_SPOTLIGHT_RELEASE_CERTIFICATE\""

OILFIND_FREE=1 OILFIND_SIGN_IDENTITY="$OIL_SPOTLIGHT_RELEASE_CERTIFICATE" OILFIND_REQUIRE_STABLE_SIGNING=0 "$PROJECT_DIR/scripts/build-app.sh"
"$PROJECT_DIR/scripts/verify-release-app.sh" "$APP_PATH"
lipo "$APP_PATH/Contents/MacOS/OilFind" -verify_arch arm64
swift "$PROJECT_DIR/scripts/verify-signature.swift" "$APP_PATH" com.oiloil.find "$REQUIREMENT"

# The 1.8.3 updater requires this top-level bundle name in release ZIP files.
archive_app="$stage/oil-spotlight.app"
ditto "$APP_PATH" "$archive_app"
ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$ARCHIVE_PATH"
rm -rf "$archive_app"
LAUNCH_ARGUMENTS=(--requirement "$REQUIREMENT" "$ARCHIVE_PATH")
if [[ "${OILFIND_ISOLATED_LAUNCH_CHECK:-0}" == 1 ]]; then
    LAUNCH_ARGUMENTS=(--isolated-instance "${LAUNCH_ARGUMENTS[@]}")
fi
python3 Tests/Scripts/test_packaged_launch.py "${LAUNCH_ARGUMENTS[@]}"
node --experimental-strip-types scripts/generate-update-manifest.mjs \
    "$APP_PATH/Contents/Info.plist" "$ARCHIVE_PATH" "$stage/oil-spotlight-update.json"
python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$stage" "$RELEASE_DIR"
printf 'Release files: %s\n' "$RELEASE_DIR"
