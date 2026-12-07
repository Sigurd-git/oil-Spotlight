#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

: "${OILFIND_SIGN_IDENTITY:?Set the fork's Developer ID Application identity}"
: "${OIL_SPOTLIGHT_TEAM_ID:?Set the fork's Apple Developer team ID}"
: "${OILFIND_NOTARY_PROFILE:?Set the notarytool credential profile}"
[[ "$OIL_SPOTLIGHT_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { printf '%s\n' 'Invalid Apple Developer team ID.' >&2; exit 1; }

APP_PATH="$PROJECT_DIR/build/oil-spotlight.app"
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
REQUIREMENT="identifier \"com.oiloil.find\" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = \"$OIL_SPOTLIGHT_TEAM_ID\""

OILFIND_FREE=1 "$PROJECT_DIR/scripts/build-app.sh"
"$PROJECT_DIR/scripts/verify-release-app.sh" "$APP_PATH"
lipo -verify_arch arm64 "$APP_PATH/Contents/MacOS/OilFind"
swift "$PROJECT_DIR/scripts/verify-signature.swift" "$APP_PATH" com.oiloil.find "$REQUIREMENT"

# Notarize the signed app, then archive the stapled bundle for distribution.
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$stage/notary.zip"
notary_arguments=(--keychain-profile "$OILFIND_NOTARY_PROFILE")
if [[ -n "${OIL_SPOTLIGHT_NOTARY_KEYCHAIN:-}" ]]; then
    notary_arguments+=(--keychain "$OIL_SPOTLIGHT_NOTARY_KEYCHAIN")
fi
xcrun notarytool submit "$stage/notary.zip" "${notary_arguments[@]}" \
    --wait --output-format json > "$stage/notary.json"
python3 - "$stage/notary.json" <<'PY'
import json
import sys
with open(sys.argv[1]) as source:
    result = json.load(source)
if result.get("status") != "Accepted":
    raise SystemExit(f"Notarization failed for submission {result.get('id', 'unknown')}.")
PY
xcrun stapler staple "$APP_PATH"
rm -f "$stage/notary.zip" "$stage/notary.json"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ARCHIVE_PATH"
LAUNCH_ARGUMENTS=(--developer-id "$ARCHIVE_PATH")
if [[ "${OILFIND_ISOLATED_LAUNCH_CHECK:-0}" == 1 ]]; then
    LAUNCH_ARGUMENTS=(--isolated-instance "${LAUNCH_ARGUMENTS[@]}")
fi
python3 Tests/Scripts/test_packaged_launch.py "${LAUNCH_ARGUMENTS[@]}"
node --experimental-strip-types scripts/generate-update-manifest.mjs \
    "$APP_PATH/Contents/Info.plist" "$ARCHIVE_PATH" "$stage/oil-spotlight-update.json"
python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$stage" "$RELEASE_DIR"
printf 'Release files: %s\n' "$RELEASE_DIR"
