#!/bin/bash
# Real cross-process Keychain/AES validation with a disposable self-signed identity.
# No SwiftPM build, login keychain writes, or search-list/default/trust changes.
set -euo pipefail
umask 077

repo=$(cd "$(dirname "$0")/.." && pwd)
[[ $(uname -s) == Darwin ]] || { echo 'FAIL requires macOS'; exit 1; }
partition_mode=''
case "${1:-}" in
    '') [[ $# == 0 ]] || exit 2 ;;
    --release-partition) partition_mode=denied ;;
    --release-partition-allow) partition_mode=authorize ;;
    --release-partition-cancel) partition_mode=cancel ;;
    *) echo 'Usage: scripts/verify-clipboard-upgrade.sh [--release-partition|--release-partition-allow|--release-partition-cancel]'; exit 2 ;;
esac
[[ $# -le 1 ]] || exit 2
if [[ "$partition_mode" == authorize || "$partition_mode" == cancel ]]; then
    [[ -t 0 && -t 1 ]] || { echo 'FAIL an interactive macOS desktop terminal is required'; exit 2; }
fi
architecture=$(uname -m)
case "$architecture" in arm64|x86_64) ;; *) echo 'FAIL unsupported macOS architecture'; exit 1 ;; esac
build_command=(swift build --package-path "$repo")
case "${OILFIND_BUILD_SYSTEM:-}" in
    '') ;;
    native|swiftbuild|xcode) build_command+=(--build-system "$OILFIND_BUILD_SYSTEM") ;;
    *) echo 'FAIL OILFIND_BUILD_SYSTEM must be native, swiftbuild or xcode'; exit 2 ;;
esac
build_directory=$("${build_command[@]}" --show-bin-path)
[[ -d "$build_directory" ]] || {
    echo 'FAIL swift build output directory unavailable; no build will be run'
    exit 1
}
if [[ "$build_directory" == */Products/Debug || "$build_directory" == */Products/Release ]]; then
    build_root="${build_directory%/Products/*}"
else
    build_root="$build_directory"
fi
modules="$build_directory/Modules"
if [[ ! -e "$modules/OilFindCore.swiftmodule" || ! -e "$modules/OilFindApp.swiftmodule" ]]; then
    modules="$build_directory"
fi
module_map="$build_directory/COilFind.build/module.modulemap"
if [[ ! -f "$module_map" ]]; then
    module_map="$build_root/Intermediates.noindex/GeneratedModuleMaps/COilFind.modulemap"
fi
[[ -e "$modules/OilFindCore.swiftmodule" && -e "$modules/OilFindApp.swiftmodule" && -f "$module_map" ]] || {
    echo "FAIL OilFindCore, OilFindApp or COilFind module artifacts missing under $build_root; no build will be run"
    exit 1
}
mkdir -p "$repo/build/validation"
evidence=$(mktemp -d "$repo/build/validation/clipboard-upgrade.XXXXXXXX")
temporary=$(mktemp -d /private/tmp/oil-clipboard-upgrade.XXXXXXXX)
chmod 700 "$temporary" "$evidence"
keychain="$temporary/isolated.keychain"
if [[ -n "$partition_mode" ]]; then
    # securityd creates the legacy database format outside Library/Keychains.
    # A private directory with that layout enables partitions without using
    # the current account's Library or its login keychain.
    mkdir -p "$temporary/Library/Keychains"
    keychain="$temporary/Library/Keychains/isolated.keychain"
fi
admin="$temporary/keychain-admin"
probe="$repo/Tests/Integration/ClipboardUpgradeProbe.swift"
identifier='test.oilfind.clipboard-upgrade.stable'
if [[ -n "$partition_mode" ]]; then identifier='com.oiloil.find'; fi
finished=0

snapshot() {
    local output=$1
    {
        /usr/bin/security list-keychains -d user
        /usr/bin/security list-keychains -d system
        /usr/bin/security list-keychains -d common
        /usr/bin/security default-keychain -d user
        /usr/bin/security default-keychain -d system
        /usr/bin/security dump-trust-settings || true
        /usr/bin/security dump-trust-settings -d || true
        /usr/bin/security dump-trust-settings -s || true
    } > "$output" 2>&1
}
cleanup() {
    local status=$?
    trap - EXIT INT TERM
    if [[ -x "$admin" && ( -f "$keychain" || -f "${keychain}-db" ) ]]; then
        if ! "$admin" delete "$keychain" >> "$evidence/results.log" 2>&1; then
            echo 'FAIL owned-keychain cleanup; private directory retained for manual investigation'
            status=1
        fi
    fi
    snapshot "$evidence/global-after.txt"
    if ! cmp -s "$evidence/global-before.txt" "$evidence/global-after.txt"; then
        echo 'FAIL search-list/default/trust snapshot changed; no global restore attempted'
        status=1
    else
        echo "PASS global-search-list-default-trust-unchanged sha256=$(shasum -a 256 "$evidence/global-after.txt" | awk '{print $1}')"
    fi
    # Failed validation retains only synthetic archives, hashes and diagnostic logs.
    # Private signing material is removed even if Keychain deletion failed.
    rm -f "$temporary"/*.pem "$temporary"/*.p12 "$temporary"/password
    if [[ ! -f "$keychain" && ! -f "${keychain}-db" ]]; then rm -rf "$temporary"; fi
    if [[ $status == 0 && $finished == 1 ]]; then echo 'PASS disposable-self-signed-upgrade'; fi
    echo "Evidence: $evidence"
    exit "$status"
}
snapshot "$evidence/global-before.txt"
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Bound each process. Only the explicit desktop phase allows a system dialog.
operation_timeout=45
bounded() {
    local pid timer status=0
    "$@" >> "$evidence/results.log" 2>&1 & pid=$!
    ( sleep "$operation_timeout"; kill -TERM "$pid" 2>/dev/null || true ) & timer=$!
    wait "$pid" || status=$?
    kill "$timer" 2>/dev/null || true
    wait "$timer" 2>/dev/null || true
    if [[ $status != 0 ]]; then
        awk '/^(PASS|FAIL) /' "$evidence/results.log"
        echo "FAIL bounded operation exit=$status; stopping without interactive fallback"
        exit "$status"
    fi
}
echo "Compiling standalone probes: -O, Swift 5, $architecture macOS 14; existing modules read only"
compile=(-O -swift-version 5 -target "$architecture-apple-macosx14.0" -module-cache-path "$temporary/module-cache")
bounded /usr/bin/xcrun swiftc "${compile[@]}" -parse-as-library -D KEYCHAIN_ADMIN "$probe" -o "$admin"
storage_sources=(ClipboardHistory ClipboardImage ClipboardKeyAccess ClipboardKeyServiceClient CaptureDocument CaptureStorage)
baseline=b5570985601306f90c61b5a6b006e6954765a9fa # spotlight-v1.8.4
if [[ -n "$partition_mode" ]]; then
    mkdir "$temporary/baseline"
    if ! git -C "$repo" cat-file -e "$baseline^{commit}"; then
        echo 'FAIL the spotlight-v1.8.4 baseline is absent; fetch that tag before running the probe'
        exit 1
    fi
fi
# Freeze both revisions of the production storage sources before compiling.
for source in "${storage_sources[@]}"; do
    cp "$repo/Sources/OilFindApp/$source.swift" "$temporary/$source.swift"
    if [[ -n "$partition_mode" ]]; then
        git -C "$repo" show "$baseline:Sources/OilFindApp/$source.swift" > "$temporary/baseline/$source.swift"
    fi
done
shasum -a 256 "$temporary/ClipboardHistory.swift" "$temporary/ClipboardImage.swift" "$temporary/ClipboardKeyAccess.swift" \
    "$temporary/ClipboardKeyServiceClient.swift" "$temporary/CaptureDocument.swift" \
    "$temporary/CaptureStorage.swift" > "$evidence/production.sha256"
for version in v1 v2; do
    flags=(-D UPGRADE_V2)
    source_root="$temporary"
    if [[ $version == v1 ]]; then
        flags=(-D UPGRADE_V1)
        if [[ -n "$partition_mode" ]]; then source_root="$temporary/baseline"; fi
    fi
    sources=()
    for source in "${storage_sources[@]}"; do sources+=("$source_root/$source.swift"); done
    bounded /usr/bin/xcrun swiftc "${compile[@]}" -parse-as-library "${flags[@]}" \
        -I "$modules" -Xcc "-fmodule-map-file=$module_map" \
        "${sources[@]}" "$probe" -o "$temporary/$version"
done
printf '%s' "$(openssl rand -hex 32)" > "$temporary/password"
bounded "$admin" create "$keychain" "$temporary/password"
snapshot "$evidence/global-created.txt"
cmp -s "$evidence/global-before.txt" "$evidence/global-created.txt" || { echo 'FAIL keychain creation changed global settings'; exit 1; }
cat > "$temporary/certificate.cnf" <<'EOF'
[req]
distinguished_name=subject
x509_extensions=extensions
prompt=no
[subject]
CN=Oil Find Disposable Upgrade Validation
[extensions]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF
bounded /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1 \
    -config "$temporary/certificate.cnf" -keyout "$temporary/private.pem" -out "$temporary/certificate.pem"
bounded /usr/bin/openssl pkcs12 -export -inkey "$temporary/private.pem" -in "$temporary/certificate.pem" \
    -out "$temporary/identity.p12" -passout "file:$temporary/password"
signing_inputs=("$temporary/v1" "$temporary/v2")
if [[ -n "$partition_mode" ]]; then
    signing_inputs=("$temporary/v1.app" "$temporary/v2.app")
    for version in v1 v2; do
        bundle="$temporary/$version.app"
        mkdir -p "$bundle/Contents/MacOS"
        mv "$temporary/$version" "$bundle/Contents/MacOS/OilFind"
        cat > "$bundle/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>OilFind</string>
<key>CFBundleIdentifier</key><string>com.oiloil.find</string>
<key>CFBundleName</key><string>Oil Spotlight Upgrade Test</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>OilFindUpdateChannel</key><string>spotlight-fork</string>
</dict></plist>
EOF
    done
fi
bounded "$admin" import-sign "$keychain" "$temporary/identity.p12" "${signing_inputs[@]}" "$identifier" "$temporary/password"
rm -f "$temporary/private.pem" "$temporary/certificate.pem" "$temporary/identity.p12"
for version in v1 v2; do
    path="$temporary/$version"
    executable="$path"
    if [[ -n "$partition_mode" ]]; then path="$path.app"; executable="$path/Contents/MacOS/OilFind"; fi
    bounded /usr/bin/codesign --verify --strict "$path"
    /usr/bin/codesign -d -r- "$path" > "$evidence/$version.requirement" 2>&1
    sed -n '/^designated => /p' "$evidence/$version.requirement" > "$evidence/$version.dr"
    [[ -s "$evidence/$version.dr" ]] || { echo 'FAIL absent designated requirement'; exit 1; }
    shasum -a 256 "$executable" | awk '{print $1}' > "$evidence/$version.digest"
    /usr/bin/codesign -dvvv "$path" 2>&1 | sed -n 's/^CDHash=//p' > "$evidence/$version.cdhash"
    [[ $(cat "$evidence/$version.cdhash") =~ ^[[:xdigit:]]{40}$ ]] || { echo 'FAIL missing CDHash'; exit 1; }
    bounded /usr/bin/codesign -d "--extract-certificates=$temporary/$version-certificate" "$path"
done
cmp -s "$evidence/v1.dr" "$evidence/v2.dr" || { echo 'FAIL designated requirements differ'; exit 1; }
cmp -s "$temporary/v1-certificate0" "$temporary/v2-certificate0" || { echo 'FAIL signing certificates differ'; exit 1; }
if cmp -s "$evidence/v1.digest" "$evidence/v2.digest"; then echo 'FAIL version binary digests identical'; exit 1; fi
echo "PASS same-certificate same-identifier same-designated-requirement sha256=$(shasum -a 256 "$evidence/v1.dr" | awk '{print $1}')"
echo "PASS distinct-binaries v1=$(cat "$evidence/v1.digest") v2=$(cat "$evidence/v2.digest")"
if cmp -s "$evidence/v1.cdhash" "$evidence/v2.cdhash"; then echo 'FAIL code directories have identical CDHashes'; exit 1; fi
echo "PASS distinct-CDHashes v1=$(cat "$evidence/v1.cdhash") v2=$(cat "$evidence/v2.cdhash")"

mkdir "$evidence/history"
if [[ -n "$partition_mode" ]]; then
    # Restrict only the single synthetic item in the explicitly named disposable
    # keychain. Use the same installed bundle path for both signed processes.
    app="$temporary/Oil Spotlight.app"
    binary="$app/Contents/MacOS/OilFind"
    mv "$temporary/v1.app" "$app"
    bounded "$binary" partition-seed "$evidence/history" "$keychain"
    bounded "$binary" partition-read-old "$evidence/history" "$keychain"
    bounded /usr/bin/security set-generic-password-partition-list -s com.oiloil.find.clipboard-history -a aes-gcm-v1 \
        -S "cdhash:$(cat "$evidence/v1.cdhash")" -k "$(cat "$temporary/password")" "$keychain"
    if ! awk '$1 == "version:" && $2 >= 512 { found = 1 } END { exit !found }' "$evidence/results.log"; then
        echo 'FAIL isolated keychain does not use the partitioned database format'
        exit 1
    fi
    rm -f "$temporary/password"
    bounded "$binary" partition-read-old "$evidence/history" "$keychain"
    find "$evidence/history" -type f -name '*.encrypted' -exec shasum -a 256 '{}' + | LC_ALL=C sort > "$evidence/before.sha256"
    [[ $(wc -l < "$evidence/before.sha256") -eq 7 ]] || { echo 'FAIL missing synthetic ciphertext'; exit 1; }
    mv "$app" "$temporary/v1.app"
    mv "$temporary/v2.app" "$app"
    bounded "$binary" partition-denied "$evidence/history" "$keychain"
    if [[ "$partition_mode" != denied ]]; then
        if [[ "$partition_mode" == authorize ]]; then echo 'When Keychain prompts, choose Always Allow for the synthetic item.'
        else echo 'When Keychain prompts, cancel or deny access to the synthetic item.'; fi
        operation_timeout=130
        bounded "$binary" "partition-$partition_mode" "$evidence/history" "$keychain"
        operation_timeout=45
    fi
    find "$evidence/history" -type f -name '*.encrypted' -exec shasum -a 256 '{}' + | LC_ALL=C sort > "$evidence/after.sha256"
    cmp -s "$evidence/before.sha256" "$evidence/after.sha256" || { echo 'FAIL original ciphertext changed'; exit 1; }
    echo 'PASS screenshot, material and clipboard ciphertext unchanged during authorization and denial checks'
    if [[ "$partition_mode" == authorize ]]; then
        bounded "$binary" partition-write-new "$evidence/history" "$keychain"
        bounded "$binary" partition-read-new "$evidence/history" "$keychain"
    elif [[ "$partition_mode" == cancel ]]; then
        bounded "$binary" partition-denied "$evidence/history" "$keychain"
    fi
    awk '/^(PASS|FAIL) /' "$evidence/results.log"
    finished=1; exit 0
fi
rm -f "$temporary/password"
bounded "$temporary/v1" createlegacy "$evidence/history" "$keychain"
bounded "$temporary/v2" upgrade "$evidence/history" "$keychain"
bounded "$temporary/v2" restore "$evidence/history" "$keychain"
bounded "$temporary/v2" missing "$evidence/history" "$keychain"
mkdir "$evidence/corrupt"
cp "$evidence/history/history.encrypted" "$evidence/corrupt/history.encrypted"
# Append bytes to invalidate the real authenticated ciphertext without printing it.
printf '\001\002\003' >> "$evidence/corrupt/history.encrypted"
bounded "$temporary/v2" corrupt "$evidence/corrupt" "$keychain"
# Same content and identifier, different (ad-hoc) identity. No access-list changes.
cp "$temporary/v2" "$temporary/adhoc"
bounded /usr/bin/codesign --force --sign - --identifier "$identifier" "$temporary/adhoc"
bounded "$temporary/adhoc" denied "$evidence/history" "$keychain"
bounded "$temporary/v2" restore "$evidence/history" "$keychain"
awk '/^(PASS|FAIL) /' "$evidence/results.log"
finished=1
