#!/bin/bash
# Creates and restores the two keys that every release needs: the signing certificate and the Sparkle update key.
#
#   release-keys.sh create <new folder>               makes both keys, once, and saves an encrypted backup
#   release-keys.sh restore <backup> <new keychain>   puts the certificate into its own keychain file for build.sh --release
#   release-keys.sh update-key <backup>               writes the update key to a pipe, for Sparkle's sign_update --ed-key-file -
#
# Asks for the password, or reads it from standard input if that is not a terminal.
# Private keys and the password are never printed or passed as arguments. They travel through pipes between the programs below.
# See docs/releasing.md for what remains.
set -euo pipefail
set +xva  # no tracing, which would print secrets, and no automatic export to other programs
export LC_ALL=C  # the character ranges below depend on the language otherwise
umask 077
unset PASSWORD KEY CERTIFICATE UPDATE_KEY AGAIN ONCE
NAME="Proofly Release"
OPENSSL=/usr/bin/openssl
here=$(cd "$(dirname "$0")" && pwd)
. "$here/private-keychain-home.sh"

fail() { echo "$1" >&2; exit 1; }
usage() { sed -n '4,6s/^# *//p' "$0" >&2; exit 1; }

temp=$(mktemp -d)
terminal=$(stty -g 2>/dev/null) || terminal=
unfinished=
clean() {
    rm -rf "$temp"
    [ -z "$unfinished" ] || rm -f "$unfinished"
    [ -z "$terminal" ] || stty "$terminal"  # Ctrl-C at the password prompt would leave typing invisible
    remove_private_home || exit 1
}
trap clean EXIT
trap 'exit 1' INT TERM HUP

read_password() {  # prompt, variable
    if [ -t 0 ]; then
        read -rsp "$1: " "$2"
        echo >&2
    else
        IFS= read -r "$2" || fail "No password."
    fi
}

# Runs a program that reads the password from file descriptor 3, and keeps standard input for the data.
with_password() { "$@" 3< <(printf '%s\n' "$PASSWORD"); }
cipher() { with_password $OPENSSL enc -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -salt -pass fd:3 "$@"; }

public_part_of_key() { printf '%s\n' "$KEY" | $OPENSSL rsa -pubout 2>/dev/null; }
public_part_of_certificate() { printf '%s\n' "$CERTIFICATE" | $OPENSSL x509 -noout -pubkey 2>/dev/null; }

open_backup() {  # sets KEY, CERTIFICATE and UPDATE_KEY
    local text
    [ -f "$1" ] || fail "There is no backup at $1."
    # A wrong password can produce garbage without an error, so everything is checked below.
    text=$(cipher -d -in "$1" 2>/dev/null | LC_ALL=C tr -d '\000') || fail "Wrong password, or the backup is damaged."
    KEY=$(printf '%s\n' "$text" | LC_ALL=C sed -n '/^-----BEGIN RSA PRIVATE KEY/,/^-----END RSA PRIVATE KEY/p')
    CERTIFICATE=$(printf '%s\n' "$text" | LC_ALL=C sed -n '/^-----BEGIN CERTIFICATE/,/^-----END CERTIFICATE/p')
    UPDATE_KEY=$(printf '%s\n' "$text" | LC_ALL=C sed -n 's/^UPDATE_KEY=//p')
    [ -n "$KEY" ] && [ -n "$CERTIFICATE" ] && [ -n "$UPDATE_KEY" ] || fail "Wrong password, or the backup is damaged."
    [ "$(public_part_of_key)" = "$(public_part_of_certificate)" ] || fail "The key and the certificate in the backup do not belong together."
    PUBLIC_UPDATE_KEY=$(printf '%s\n' "$UPDATE_KEY" | /usr/bin/swift "$here/public-update-key.swift") || fail "The update key in the backup is damaged."
}

show_public_parts() {
    echo "Certificate SHA-1:  $(printf '%s\n' "$CERTIFICATE" | $OPENSSL x509 -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
    echo "Valid until:        $(printf '%s\n' "$CERTIFICATE" | $OPENSSL x509 -noout -enddate | sed 's/.*=//')"
    echo "Public update key:  $PUBLIC_UPDATE_KEY"
}

create() {
    local folder=$1 parent
    [ ! -e "$folder" ] && [ ! -L "$folder" ] || fail "$folder already exists. Existing keys are never replaced, so choose a new folder."
    parent=$(cd "$(dirname "$folder")" && pwd) || fail "The folder around $folder does not exist."
    if git -C "$parent" rev-parse --is-inside-work-tree >/dev/null 2>&1; then fail "$folder is inside a Git repository. Keep the keys out of it."; fi

    [ ! -t 0 ] || echo "Choose a password of at least 20 characters and keep it in a password manager. Without it the backup is useless." >&2
    read_password "Password" PASSWORD
    [ ${#PASSWORD} -ge 20 ] || fail "The password must have at least 20 characters."
    # The keychain tool cannot read other characters reliably.
    case "$PASSWORD" in *[!\ -~]*|*\"*|*\\*) fail "Use only plain letters, digits, spaces and symbols, without \" and \\." ;; esac
    read_password "Password again" AGAIN
    [ "$PASSWORD" = "$AGAIN" ] || fail "The passwords are different."

    cat > "$temp/certificate.cnf" <<C
[req]
prompt = no
distinguished_name = name
x509_extensions = use
[name]
CN = $NAME
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
C
    KEY=$($OPENSSL genrsa 3072 2>/dev/null)
    CERTIFICATE=$(printf '%s\n' "$KEY" | $OPENSSL req -new -x509 -sha256 -days 7305 -set_serial "0x$($OPENSSL rand -hex 8)" \
        -config "$temp/certificate.cnf" -key /dev/stdin)
    UPDATE_KEY=$($OPENSSL rand -base64 32)

    mkdir "$temp/new"
    printf '%s\n%s\nUPDATE_KEY=%s\n' "$KEY" "$CERTIFICATE" "$UPDATE_KEY" | cipher -out "$temp/new/proofly-release-keys.backup"
    # Read it back before anyone relies on it.
    local made="$KEY$CERTIFICATE$UPDATE_KEY"
    open_backup "$temp/new/proofly-release-keys.backup"
    [ "$made" = "$KEY$CERTIFICATE$UPDATE_KEY" ] || fail "The backup could not be read back. Nothing was saved."
    show_public_parts > "$temp/new/public.txt"
    mkdir "$folder"  # fails if it appeared in the meantime
    cp "$temp/new/proofly-release-keys.backup" "$temp/new/public.txt" "$folder/"

    cat "$folder/public.txt"
    echo "Saved the encrypted backup in $folder. Copy it to two other places, away from its password."
}

restore() {
    local keychain=$2 folder result
    [ ! -e "$keychain" ] && [ ! -L "$keychain" ] || fail "$keychain already exists. Existing keys are never replaced, so choose a new name."
    folder=$(cd "$(dirname "$keychain")" && pwd -P) || fail "The folder around $keychain does not exist."
    keychain=$folder/$(basename "$keychain")
    case "$keychain" in *[!A-Za-z0-9\ /._-]*) fail "Use only letters, digits, spaces and . _ - in the path of the keychain." ;; esac
    read_password "Password of the backup" PASSWORD
    open_backup "$1"

    # macOS imports a key with its certificate only from a file in an old format with weak encryption.
    # So the file gets a random password of its own and is removed right after.
    ONCE=$($OPENSSL rand -hex 32)
    printf '%s\n' "$CERTIFICATE" > "$temp/certificate.pem"
    printf '%s\n' "$KEY" | $OPENSSL pkcs12 -export -name "$NAME" -inkey /dev/stdin -in "$temp/certificate.pem" \
        -out "$temp/import.p12" -passout fd:3 3< <(printf '%s\n' "$ONCE")

    # Keeps the default keychain and the search list out of reach.
    make_private_home "$keychain" || exit 1
    # Commands on standard input, because arguments are visible to other programs.
    unfinished=$keychain
    result=$(printf '%s\n' \
        "create-keychain -p \"$PASSWORD\" \"$keychain\"" \
        "import \"$temp/import.p12\" -k \"$keychain\" -f pkcs12 -P $ONCE -T /usr/bin/codesign" \
        "set-key-partition-list -S apple: -s -k \"$PASSWORD\" \"$keychain\"" | HOME="$PRIVATE_HOME" /usr/bin/security -i 2>&1) || true
    rm -f "$temp/import.p12"
    case "$result" in *": returned "*) fail "macOS could not put the certificate into the keychain." ;; esac
    /usr/bin/security find-identity -p codesigning "$keychain" | grep -q "\"$NAME\"" || fail "The new keychain has no certificate."

    remove_private_home || exit 1
    unfinished=

    show_public_parts
    echo "Restored the certificate to $keychain. It has the password of the backup."
}

case "${1-}:$#" in
    create:2) create "$2" ;;
    restore:3) restore "$2" "$3" ;;
    update-key:2)
        [ ! -t 1 ] || fail "This would show the private update key. Send it to another program through a pipe."
        read_password "Password of the backup" PASSWORD
        open_backup "$2"
        printf '%s\n' "$UPDATE_KEY" ;;
    *) usage ;;
esac
