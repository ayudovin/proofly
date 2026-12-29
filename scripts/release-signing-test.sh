#!/bin/bash
# Makes throwaway keys, signs two releases with them and compares the two. Everything stays in a temporary folder.
# Starts no build of Proofly, and does not touch the default keychain, the keychain search list or the trust settings.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/tmp"
export TMPDIR=$dir/tmp  # shows what the scripts leave behind
trap 'exit 1' INT TERM
fail() { echo "FAIL $1"; exit 1; }
ok() { echo "ok   $1"; }
keychain_settings() { security default-keychain; security login-keychain; security list-keychains; security dump-trust-settings; security dump-trust-settings -d; } 2>&1
before=$(keychain_settings || true)

# New for each run, with the symbols that a shell could trip over.
password="a; \$b \`c\` #$(openssl rand -hex 12)"
keys=$dir/repo/scripts/release-keys.sh
mkdir "$dir/repo"
cp -R Package.swift Sources assets scripts build.sh "$dir/repo/"
# Use llama.cpp from an earlier build instead of downloading it again.
mkdir "$dir/repo/.build"
for cache in .build/llama-*/; do [ ! -d "$cache" ] || cp -R "${cache%/}" "$dir/repo/.build/"; done
# --release asks origin for earlier releases. Here there are none.
git init -q --bare "$dir/origin"
git init -q "$dir/repo"
git -C "$dir/repo" remote add origin "$dir/origin"

stops() {  # text the output must have, name of the check, command. Standard input goes to the command.
    local wanted=$1 name=$2 output; shift 2
    if output=$("$@" 2>&1); then fail "$name: it went on: $output"; fi
    case "$output" in *"$wanted"*) ok "$name" ;; *) fail "$name: $output" ;; esac
}
version() { printf 'VERSION=%s\nBUILD=%s\n' "$1" "$2" > "$dir/repo/version.env"; }
public_key=
release() { RELEASE_KEYCHAIN=$1 UPDATE_PUBLIC_KEY=$public_key "$dir/repo/build.sh" --release; }

# Keys
output=$(printf '%s\n' "$password" "$password" | "$keys" create "$dir/keys" 2>&1) || fail "creating keys: $output"
backup=$dir/keys/proofly-release-keys.backup
sum=$(shasum "$backup")
stops "already exists" "existing keys are not replaced" "$keys" create "$dir/keys" < <(printf '%s\n' "$password" "$password")
[ "$sum" = "$(shasum "$backup")" ] || fail "the backup changed"
stops "inside a Git repository" "keys are not saved in a repository" "$keys" create "$dir/repo/keys" < <(printf '%s\n' "$password" "$password")
stops "at least 20" "short passwords are refused" "$keys" create "$dir/short" < <(printf 'short\nshort\n')
stops "different" "two different passwords are refused" "$keys" create "$dir/typo" < <(printf '%s\n' "$password" "$password.")
[ ! -e "$dir/short" ] && [ ! -e "$dir/typo" ] || fail "a refused password left files"

# Restoring
output+=$(printf '%s\n' "$password" | "$keys" restore "$backup" "$dir/one.keychain-db" 2>&1) || fail "restoring: $output"
stops "Wrong password" "a wrong password is refused" "$keys" restore "$backup" "$dir/wrong.keychain-db" < <(printf '%s.\n' "$password")
[ ! -e "$dir/wrong.keychain-db" ] || fail "a wrong password left a keychain"
stops "already exists" "an existing keychain is not replaced" "$keys" restore "$backup" "$dir/one.keychain-db" < <(printf '%s\n' "$password")
update_key=$(printf '%s\n' "$password" | "$keys" update-key "$backup")
[ "$(printf '%s\n' "$update_key" | swift scripts/public-update-key.swift)" = "$(sed -n 's/^Public update key: *//p' "$dir/keys/public.txt")" ] || fail "the update key does not match its public key"
ok "the certificate and the update key can be restored"
case "$output" in *"$password"*|*"$update_key"*|*"PRIVATE KEY"*) fail "a secret was printed" ;; esac
if grep -rqaF -e "$password" -e "$update_key" -e "PRIVATE KEY" "$dir/keys" "$dir/one.keychain-db"; then fail "a secret is not encrypted"; fi
ok "no secret is printed or saved unencrypted"

# A release needs the certificate
version 0.8 8
stops "needs the release certificate" "a release without a keychain stops" release ""
SIGN_IDENTITY=- stops "needs the release certificate" "SIGN_IDENTITY does not replace it" release ""
. scripts/private-keychain-home.sh
make_private_home "$dir/empty.keychain-db" || fail "no private home"
HOME=$PRIVATE_HOME security create-keychain -p "$(openssl rand -hex 12)" "$dir/empty.keychain-db"
remove_private_home || fail "the keychain settings changed"
stops "exactly one certificate" "a release with an empty keychain stops" release "$dir/empty.keychain-db"
[ ! -e "$dir/repo/build" ] || fail "a refused release left an app"

stops "needs the public update key" "a release without the update key stops" release "$dir/one.keychain-db"
public_key=c2hvcnQ= stops "not a public update key" "a release with a wrong update key stops" release "$dir/one.keychain-db"
UPDATE_FEED=http://example.com/appcast.xml public_key=$(sed -n 's/^Public update key: *//p' "$dir/keys/public.txt") \
    stops "must start with https" "a release with an unsafe feed address stops" release "$dir/one.keychain-db"
[ ! -e "$dir/repo/build" ] || fail "a refused release left an app"
public_key=$(sed -n 's/^Public update key: *//p' "$dir/keys/public.txt")

# Two releases, the second with a restored certificate
"$dir/repo/build.sh" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "ordinary build"; }
mv "$dir/repo/build/Proofly.app" "$dir/adhoc.app"
release "$dir/one.keychain-db" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "release build"; }
mv "$dir/repo/build/Proofly.app" "$dir/one.app"
rm "$dir/one.keychain-db"
printf '%s\n' "$password" | "$keys" restore "$backup" "$dir/two.keychain-db" > /dev/null
version 0.9 9
release "$dir/two.keychain-db" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "second release build"; }
mv "$dir/repo/build/Proofly.app" "$dir/two.app"

requirement() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p'; }
satisfies() { codesign --verify -R="$(requirement "$2")" "$1" 2>/dev/null; }
satisfies "$dir/one.app" "$dir/two.app" && satisfies "$dir/two.app" "$dir/one.app" || fail "the two releases have different identities"
ok "each release satisfies the other's requirement: $(requirement "$dir/two.app")"
if satisfies "$dir/adhoc.app" "$dir/one.app"; then fail "an ad-hoc build passes as a release"; fi
ok "an ad-hoc build does not"
codesign --verify --deep --strict "$dir/one.app" && codesign --verify --deep --strict "$dir/two.app" || fail "a signature is not valid"
ok "both signatures are valid"
with_exception=
sparkle=$dir/two.app/Contents/Frameworks/Sparkle.framework
for file in "$dir/two.app/Contents/MacOS/"* "$dir/two.app/Contents/Helpers/"* "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do
    details=$(codesign -dv "$file" 2>&1)
    case "$details" in *"flags=0x10000(runtime)"*) ;; *) fail "no hardened runtime: $file" ;; esac
    entitlements=$(codesign -d --entitlements - --xml "$file" 2>/dev/null)
    if [ -n "$entitlements" ]; then
        [ "$(printf '%s' "$entitlements" | plutil -convert json -o - -)" = '{"com.apple.security.cs.disable-library-validation":true}' ] || fail "other entitlements: $file"
        with_exception+="$(basename "$file") "
    fi
done
[ "$with_exception" = "Proofly llama-server " ] || fail "programs with the exception: $with_exception"
ok "all programs have the hardened runtime, and only Proofly and llama-server have the exception"

setting() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
[ "$(setting "$dir/two.app" SUPublicEDKey)" = "$public_key" ] && [ "$(setting "$dir/two.app" SUFeedURL)" = "https://github.com/ayudovin/proofly/releases/latest/download/appcast.xml" ] ||
    fail "a release has no updates, or from another address"
if grep -q "<key>SU" "$dir/adhoc.app/Contents/Info.plist"; then fail "a build without an update key has settings for updates"; fi
[ ! -e "$sparkle/XPCServices" ] && [ ! -e "$sparkle/Versions/B/XPCServices" ] || fail "Sparkle's XPC services are in the app"
[ "$(otool -l "$dir/two.app/Contents/MacOS/Proofly" | sed -n 's/^ *path \(.*\) (offset.*/\1/p' | sort | tr '\n' ' ')" = "/usr/lib/swift @executable_path/../Frameworks " ] ||
    fail "Proofly looks for libraries outside of the app"
[ -s "$dir/two.app/Contents/Resources/Sparkle-LICENSE.txt" ] || fail "Sparkle's licence is missing"
ok "a release has the update key and the feed address, an ordinary build has neither"

# The disk image
image=$dir/repo/scripts/make-disk-image.sh
disks_before=$(hdiutil info | grep -c '^/dev/' || true)
stops "not signed with the release certificate" "an ad-hoc build gets no disk image" "$image" "$dir/adhoc.app" "$dir/adhoc.dmg"
cp -R "$dir/two.app" "$dir/changed.app"
echo x >> "$dir/changed.app/Contents/Resources/AppIcon.icns"
stops "sealed resource" "a changed app gets no disk image" "$image" "$dir/changed.app" "$dir/changed.dmg"
[ ! -e "$dir/adhoc.dmg" ] && [ ! -e "$dir/changed.dmg" ] || fail "a refused app left a disk image"
"$image" "$dir/two.app" "$dir/Proofly.dmg" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "disk image"; }
sum=$(shasum "$dir/Proofly.dmg")
stops "already exists" "an existing disk image is not replaced" "$image" "$dir/one.app" "$dir/Proofly.dmg"
[ "$sum" = "$(shasum "$dir/Proofly.dmg")" ] || fail "the disk image changed"
mkdir "$dir/open"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$dir/open" "$dir/Proofly.dmg"
contents=$(ls -A "$dir/open" | tr '\n' ' ') shortcut=$(readlink "$dir/open/Applications" || true)
code_hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
same=; if codesign --verify --deep --strict "$dir/open/Proofly.app" && [ "$(code_hash "$dir/open/Proofly.app")" = "$(code_hash "$dir/two.app")" ]; then same=1; fi
hdiutil detach -quiet "$dir/open" || { sleep 2; hdiutil detach -quiet -force "$dir/open"; } || fail "the disk image cannot be closed"
[ "$contents" = "Applications Proofly.app " ] && [ "$shortcut" = /Applications ] || fail "the disk image has: $contents, and the shortcut leads to $shortcut"
[ -n "$same" ] || fail "the app in the disk image is not the release"
[ "$disks_before" = "$(hdiutil info | grep -c '^/dev/' || true)" ] || fail "a disk image is still open"
ok "the disk image has only the release and the shortcut to Applications, and opens and closes"

# Simulated systems. They only read the real settings.
mkdir "$dir/ignores" "$dir/changes"
printf '#!/bin/sh\nHOME="%s" exec /usr/bin/security "$@"\n' "$HOME" > "$dir/ignores/security"
printf '#!/bin/sh\n/usr/bin/security "$@"\n[ "$1 $HOME" != "list-keychains %s" ] || { echo x >> "%s"; wc -l < "%s"; }\n' "$HOME" "$dir/count" "$dir/count" > "$dir/changes/security"
chmod +x "$dir/ignores/security" "$dir/changes/security"
PATH=$dir/ignores:$PATH stops "does not use the private keychain list" "a release stops if macOS ignores the private home" release "$dir/two.keychain-db"
PATH=$dir/ignores:$PATH stops "does not use the private keychain list" "restoring stops too" "$keys" restore "$backup" "$dir/three.keychain-db" < <(printf '%s\n' "$password")
PATH=$dir/changes:$PATH stops "changed while this ran" "a release stops if the real settings change" release "$dir/two.keychain-db"
[ ! -e "$dir/repo/build/Proofly.app" ] && [ ! -e "$dir/three.keychain-db" ] || fail "a stopped script left its result"

RELEASE_KEYCHAIN=$dir/two.keychain-db UPDATE_PUBLIC_KEY=$public_key "$dir/repo/build.sh" --release > "$dir/log" 2>&1 &
job=$!
for _ in $(seq 100); do if compgen -G "$dir/tmp/proofly-home.*" > /dev/null; then break; fi; sleep 0.1; done
compgen -G "$dir/tmp/proofly-home.*" > /dev/null || fail "the release did not start"
[ "$(stat -f %Lp "$dir"/tmp/proofly-home.*)" = 700 ] || fail "others can open the private home"
kill -TERM $job
if wait $job; then fail "an interrupted release goes on"; fi
[ ! -e "$dir/repo/build/Proofly.app" ] || fail "an interrupted release left an app"
[ -z "$(ls "$dir/tmp" | grep -E '^(proofly-home|tmp)\.')" ] || fail "temporary folders remain: $(ls "$dir/tmp")"
ok "private homes are closed to others, and removed after success, failure and interruption"

[ "$before" = "$(keychain_settings || true)" ] || fail "the keychain or trust settings changed"
ok "the default keychain, the search list and the trust settings are unchanged"
