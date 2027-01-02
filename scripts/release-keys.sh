#!/bin/bash
# Creates and restores the two keys that every release needs. Each has its own backup file with its own password.
#
#   release-keys.sh create-certificate <new folder>        makes the signing certificate and saves an encrypted backup
#   release-keys.sh create-update-key <new folder>         makes the Sparkle update key and saves an encrypted backup
#   release-keys.sh restore <certificate backup> <new keychain>   makes a keychain file for build.sh --release
#   release-keys.sh update-key <update key backup>         writes the update key to a pipe, for make-feed.sh
#
# Asks for the password, or reads it from standard input if that is not a terminal.
# Private keys and passwords are never printed or passed as arguments. They travel through pipes between the programs below.
# See docs/releasing.md for what remains.
set -euo pipefail
set +xva  # no tracing, which would print secrets, and no automatic export to other programs
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C  # the character ranges below depend on the language otherwise
umask 077
unset PASSWORD KEY CERTIFICATE UPDATE_KEY AGAIN ONCE KEYCHAIN_PASSWORD CDPATH
NAME="Proofly Release"
OPENSSL=/usr/bin/openssl
here=$(cd "$(dirname "$0")" && pwd)
. "$here/private-keychain-home.sh"
. "$here/new-caches.sh"

fail() { echo "$1" >&2; exit 1; }
usage() { sed -n '4,7s/^# *//p' "$0" >&2; exit 1; }

temp=$(mktemp -d "${TMPDIR:-/tmp}/proofly-keys.XXXXXX")
terminal=$(stty -g 2>/dev/null) || terminal=
unfinished=
clean() {
    remove_with_caches "$temp"
    [ -z "$unfinished" ] || { rm -f "$unfinished"; echo "Removed the unfinished keychain." >&2; }
    [ -z "$terminal" ] || stty "$terminal"  # Ctrl-C at the password prompt would leave typing invisible
    remove_private_home || exit 1
}
trap clean EXIT
trap 'echo "Stopped." >&2; exit 1' INT TERM HUP QUIT

read_password() {  # prompt, variable
    if [ -t 0 ]; then
        IFS= read -rsp "$1: " "$2"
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

read_backup() {  # prints what is in the backup
    [ -f "$1" ] || fail "There is no backup at $1."
    # A wrong password can produce garbage without an error, so the callers check the content.
    cipher -d -in "$1" 2>/dev/null | LC_ALL=C tr -d '\000' || fail "Wrong password, or the backup is damaged."
}

open_certificate() {  # sets KEY and CERTIFICATE
    local text
    text=$(read_backup "$1") || exit 1
    KEY=$(printf '%s\n' "$text" | sed -n '/^-----BEGIN RSA PRIVATE KEY/,/^-----END RSA PRIVATE KEY/p')
    CERTIFICATE=$(printf '%s\n' "$text" | sed -n '/^-----BEGIN CERTIFICATE/,/^-----END CERTIFICATE/p')
    [ -n "$KEY" ] && [ -n "$CERTIFICATE" ] || fail "Wrong password, or this is not a backup of the certificate."
    [ "$(public_part_of_key)" = "$(public_part_of_certificate)" ] || fail "The key and the certificate in the backup do not belong together."
}

open_update_key() {  # sets UPDATE_KEY and PUBLIC_UPDATE_KEY
    local text
    text=$(read_backup "$1") || exit 1
    UPDATE_KEY=$(printf '%s\n' "$text" | sed -n 's/^UPDATE_KEY=//p')
    [ -n "$UPDATE_KEY" ] || fail "Wrong password, or this is not a backup of the update key."
    # Swift gets empty caches. Filling them takes a while, if no other script did it.
    [ -n "${NEW_CACHES-}" ] || [ ! -t 0 ] || [ -d "$temp/new-caches" ] || echo "Reading the key. This can take half a minute." >&2
    use_new_caches "$temp/new-caches"
    PUBLIC_UPDATE_KEY=$(printf '%s\n' "$UPDATE_KEY" | /usr/bin/swift "$here/public-update-key.swift") || fail "The update key in the backup is damaged."
}

open_with_password() {  # prompt, open_certificate or open_update_key, backup. In a terminal, a mistyped password can be typed again.
    [ -f "$3" ] || fail "There is no backup at $3."
    read_password "$1" PASSWORD
    while [ -t 0 ] && ! ("$2" "$3"); do
        echo "Try again, or press Ctrl-C to stop." >&2
        read_password "$1" PASSWORD
    done
    "$2" "$3"
}

show_certificate() {
    echo "Certificate SHA-1:  $(printf '%s\n' "$CERTIFICATE" | $OPENSSL x509 -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
    echo "Valid until:        $(printf '%s\n' "$CERTIFICATE" | $OPENSSL x509 -noout -enddate | sed 's/.*=//')"
}
show_update_key() { echo "Public update key:  $PUBLIC_UPDATE_KEY"; }

refuse_repository() {  # full path of a folder
    local folder=$1
    while :; do
        [ ! -e "$folder/.git" ] || fail "$1 is inside a Git repository. Keep the keys out of it."
        [ "$folder" != / ] || return 0
        folder=$(dirname "$folder")
    done
}

prepare_folder() {  # checks the new folder, sets NEW_FOLDER to its real path and asks for its password
    local parent
    [ ! -e "$1" ] && [ ! -L "$1" ] || fail "$1 already exists. Existing keys are never replaced, so choose a new folder."
    parent=$(cd -P "$(dirname "$1")" && pwd -P) || fail "The folder around $1 does not exist."  # -P: with a link before "..", as mkdir does it
    refuse_repository "$parent"
    NEW_FOLDER=$parent/$(basename "$1")

    [ ! -t 0 ] || echo "Choose a password of at least 20 characters that no other key has, and keep it in a password manager. Without it the backup is useless." >&2
    read_password "Password" PASSWORD
    [ ${#PASSWORD} -ge 20 ] || fail "The password must have at least 20 characters."
    # Other characters can be stored in more than one way, and would then not match on another Mac.
    case "$PASSWORD" in *[!\ -~]*) fail "Use only plain letters, digits, spaces and symbols." ;; esac
    read_password "Password again" AGAIN
    [ "$PASSWORD" = "$AGAIN" ] || fail "The passwords are different."
    mkdir "$temp/new"
}

save_folder() {  # name of the backup
    mkdir "$NEW_FOLDER"  # fails if it appeared in the meantime
    cp "$temp/new/$1" "$temp/new/public.txt" "$NEW_FOLDER/"
    cat "$NEW_FOLDER/public.txt"
    echo "Saved the encrypted backup $NEW_FOLDER/$1. Copy it to two other places, one of them offline, and away from its password."
}

create_certificate() {
    local backup=proofly-certificate.backup made
    prepare_folder "$1"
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
    printf '%s\n%s\n' "$KEY" "$CERTIFICATE" | cipher -out "$temp/new/$backup"
    # Read it back before anyone relies on it.
    made=$KEY$CERTIFICATE
    open_certificate "$temp/new/$backup"
    [ "$made" = "$KEY$CERTIFICATE" ] || fail "The backup could not be read back. Nothing was saved."
    show_certificate > "$temp/new/public.txt"
    save_folder "$backup"
}

create_update_key() {
    local backup=proofly-update-key.backup made
    prepare_folder "$1"
    made=$($OPENSSL rand -base64 32)
    printf 'UPDATE_KEY=%s\n' "$made" | cipher -out "$temp/new/$backup"
    open_update_key "$temp/new/$backup"
    [ "$made" = "$UPDATE_KEY" ] || fail "The backup could not be read back. Nothing was saved."
    show_update_key > "$temp/new/public.txt"
    save_folder "$backup"
}

restore() {
    local keychain=$2 folder result
    [ ! -e "$keychain" ] && [ ! -L "$keychain" ] || fail "$keychain already exists. Existing keys are never replaced, so choose a new name."
    folder=$(cd -P "$(dirname "$keychain")" && pwd -P) || fail "The folder around $keychain does not exist."
    refuse_repository "$folder"
    keychain=$folder/$(basename "$keychain")
    case "$keychain" in *[!A-Za-z0-9\ /._-]*) fail "Use only letters, digits, spaces and . _ - in the path of the keychain." ;; esac
    open_with_password "Password of the certificate backup" open_certificate "$1"

    # macOS imports a key only from a file, and does not read AES there. So the file is encrypted with 3DES under a random
    # password of its own, and removed right after. Not a p12 file: macOS ignores -x (not extractable) for those without saying so.
    ONCE=$($OPENSSL rand -hex 32)
    printf '%s\n' "$CERTIFICATE" > "$temp/certificate.pem"
    printf '%s\n' "$KEY" | $OPENSSL pkcs8 -topk8 -v2 des3 -out "$temp/import.pem" -passout fd:3 3< <(printf '%s\n' "$ONCE")

    # Keeps the default keychain and the search list out of reach.
    make_private_home "$keychain" || exit 1
    # The keychain gets a random password that nobody learns, so the password of the backup does not open it.
    KEYCHAIN_PASSWORD=$($OPENSSL rand -hex 32)
    # Commands on standard input, because arguments are visible to other programs.
    unfinished=$keychain
    result=$(printf '%s\n' \
        "create-keychain -p $KEYCHAIN_PASSWORD \"$keychain\"" \
        "set-keychain-settings -l -u -t 600 \"$keychain\"" \
        "import \"$temp/import.pem\" -k \"$keychain\" -t priv -f pkcs8 -w -x -P $ONCE -T /usr/bin/codesign" \
        "import \"$temp/certificate.pem\" -k \"$keychain\" -t cert -f x509" \
        "set-key-partition-list -S apple: -s -k $KEYCHAIN_PASSWORD \"$keychain\"" | HOME="$PRIVATE_HOME" /usr/bin/security -i 2>&1) || true
    rm -f "$temp/import.pem"
    case "$result" in *": returned "*) fail "macOS could not put the certificate into the keychain." ;; esac
    /usr/bin/security find-identity -p codesigning "$keychain" | grep -q "\"$NAME\"" || fail "The new keychain has no certificate."

    remove_private_home || exit 1
    unfinished=

    show_certificate
    echo "Restored the certificate to $keychain. It locks after a release, after 10 minutes without use or when the Mac sleeps, and cannot be unlocked."
    echo "Delete it after the release, and restore it again for the next one."
}

case "${1-}:$#" in
    create-certificate:2) create_certificate "$2" ;;
    create-update-key:2) create_update_key "$2" ;;
    restore:3) restore "$2" "$3" ;;
    update-key:2)
        [ ! -t 1 ] || fail "This would show the private update key. Send it to another program through a pipe."
        open_with_password "Password of the update key backup" open_update_key "$2"
        printf '%s\n' "$UPDATE_KEY" ;;
    *) usage ;;
esac
