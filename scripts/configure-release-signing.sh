#!/bin/bash
set -euo pipefail
umask 077

repo=Sigurd-git/oil-Spotlight
secret=OIL_SPOTLIGHT_SELF_SIGNED_IDENTITY
if [[ $# -ne 1 || -z "$1" ]]; then
    printf 'Usage: bash %s /path/to/encrypted-signing-backup.p12\n' "$0" >&2
    exit 2
fi
backup="$1"
existing="$(gh secret list --repo "$repo" --json name --jq "any(.[]; .name == \"$secret\")")"
if [[ "$existing" == true ]]; then
    printf '%s\n' 'The release signing secret is already configured. Keep using that identity.' >&2
    exit 1
fi
gh api "repos/$repo/actions/secrets/public-key" --silent

if [[ -e "$backup" ]]; then
    IFS= read -r -s -p 'Password for the existing PKCS#12 backup: ' password
    printf '\n'
else
    IFS= read -r -s -p 'Choose a signing backup password (at least 12 characters): ' password
    printf '\n'
    IFS= read -r -s -p 'Repeat password: ' repeated
    printf '\n'
    [[ "$password" == "$repeated" && ${#password} -ge 12 ]] || { printf '%s\n' 'Passwords must match and be at least 12 characters.' >&2; exit 1; }
    unset repeated

    directory="$(mktemp -d)"
    trap 'rm -rf "$directory"' EXIT
    cat > "$directory/certificate.cnf" <<'CERT'
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = oil-spotlight Release
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CERT
    openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 7300 \
        -keyout "$directory/private.pem" -out "$directory/certificate.pem" -config "$directory/certificate.cnf" 2>/dev/null
    printf '%s\n' "$password" | openssl pkcs12 -export -inkey "$directory/private.pem" -in "$directory/certificate.pem" \
        -name 'oil-spotlight Release' -passout stdin -out "$directory/identity.p12"
    (set -o noclobber; cat "$directory/identity.p12" > "$backup")
    printf 'Saved the encrypted signing backup to %s. Keep it and its password.\n' "$backup"
fi

printf '%s\n' "$password" | openssl pkcs12 -in "$backup" -noout -passin stdin
{
    printf '%s\n' "$password"
    base64 < "$backup" | tr -d '\n'
} | gh secret set "$secret" --repo "$repo"
unset password
printf 'Configured %s for %s.\n' "$secret" "$repo"
