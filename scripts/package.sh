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
mount_point=""
cleanup() {
    if [[ -n "$mount_point" ]]; then
        hdiutil detach "$mount_point" || hdiutil detach -force "$mount_point" || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
ARCHIVE_PATH="$stage/oil-spotlight-$VERSION.dmg"
REQUIREMENT="identifier \"com.oiloil.find\" and certificate leaf = H\"$OIL_SPOTLIGHT_RELEASE_CERTIFICATE\""

OILFIND_FREE=1 OILFIND_SIGN_IDENTITY="$OIL_SPOTLIGHT_RELEASE_CERTIFICATE" OILFIND_REQUIRE_STABLE_SIGNING=0 "$PROJECT_DIR/scripts/build-app.sh"
"$PROJECT_DIR/scripts/verify-release-app.sh" "$APP_PATH"
lipo "$APP_PATH/Contents/MacOS/OilFind" -verify_arch arm64
swift "$PROJECT_DIR/scripts/verify-signature.swift" "$APP_PATH" com.oiloil.find "$REQUIREMENT"

image_root="$stage/image"
mkdir "$image_root" "$stage/mounted"
ditto "$APP_PATH" "$image_root/Oil Spotlight.app"
ln -s /Applications "$image_root/Applications"
hdiutil create -fs HFS+ -format UDZO -volname 'Oil Spotlight' -srcfolder "$image_root" "$ARCHIVE_PATH"
rm -rf "$image_root"
hdiutil verify "$ARCHIVE_PATH"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/mounted" "$ARCHIVE_PATH"
mount_point="$stage/mounted"
LAUNCH_ARGUMENTS=(--requirement "$REQUIREMENT" "$mount_point/Oil Spotlight.app")
if [[ "${OILFIND_ISOLATED_LAUNCH_CHECK:-0}" == 1 ]]; then
    LAUNCH_ARGUMENTS=(--isolated-instance "${LAUNCH_ARGUMENTS[@]}")
fi
python3 Tests/Scripts/test_packaged_launch.py "${LAUNCH_ARGUMENTS[@]}"
hdiutil detach "$mount_point"
mount_point=""
if [[ -d "$stage/mounted" ]]; then rmdir "$stage/mounted"; fi
node --experimental-strip-types scripts/generate-update-manifest.mjs \
    "$APP_PATH/Contents/Info.plist" "$ARCHIVE_PATH" "$stage/oil-spotlight-update.json"
python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$stage" "$RELEASE_DIR"
printf 'Release files: %s\n' "$RELEASE_DIR"
