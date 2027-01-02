#!/bin/bash
# Makes throwaway keys, signs two releases with them and compares the two. Everything stays in a temporary folder.
# Works in a checkout of its own, with its own release-certificate.env. Starts no build of Proofly, and does not touch the default keychain, the keychain search list or the trust settings.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'for open in "$dir/open" "$dir"/tmp/proofly-image.*/open "$dir"/tmp/proofly-feed.*/mounts/one; do hdiutil detach -quiet -force "$open" 2>/dev/null || true; done; rm -rf "$dir"' EXIT
mkdir "$dir/tmp"
export TMPDIR=$dir/tmp  # shows what the scripts leave behind
trap 'exit 1' INT TERM
fail() { echo "FAIL $1"; exit 1; }
ok() { echo "ok   $1"; }
. scripts/patiently.sh
export NEW_CACHES=$dir/new-caches  # one for all calls of the scripts below. A release does not take it.
keychain_settings() { security default-keychain; security login-keychain; security list-keychains; security dump-trust-settings; security dump-trust-settings -d; } 2>&1
before=$(keychain_settings || true)

# New for each run, with the symbols that a shell could trip over.
password="a; \$b \`c\` \"d\\ #$(openssl rand -hex 12)"
update_password="e $(openssl rand -hex 12)"
repo=$dir/repo
keys=$repo/scripts/release-keys.sh
mkdir "$repo"
cp -R Package.swift README.md Sources assets scripts build.sh release-certificate.env update.env .gitignore "$repo/"
# Use the llama.cpp archive from an earlier build instead of downloading it again. The build checks it.
mkdir "$repo/.build"
for archive in .build/llama-*.tar.gz; do [ ! -f "$archive" ] || cp "$archive" "$repo/.build/"; done
# --release asks origin for earlier releases. Here there are none.
git init -q --bare "$dir/origin"
git init -q "$repo"
git -C "$repo" config maintenance.auto false  # it would still write in the background when the folder is removed
# For the scripts that handle keys by themselves, these programs must not be used.
mkdir "$dir/unwanted"
for name in dirname env openssl swift sed tr grep security mktemp codesign plutil hdiutil shasum find cat stty; do printf '#!/bin/sh\necho "used the wrong %s" >&2\nexit 1\n' "$name" > "$dir/unwanted/$name"; done
chmod +x "$dir/unwanted/"*
git -C "$repo" remote add origin "$dir/origin"

stops() {  # text the output must have, name of the check, command. Standard input goes to the command.
    local wanted=$1 name=$2 output; shift 2
    if output=$("$@" 2>&1); then fail "$name: it went on: $output"; fi
    case "$output" in *"$wanted"*) ok "$name" ;; *) fail "$name: $output" ;; esac
}
commit() { git -C "$repo" add -A; git -C "$repo" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m test; }
version() { printf 'VERSION=%s\nBUILD=%s\n' "$1" "$2" > "$repo/version.env"; commit; }
expect_certificate() { printf 'CERTIFICATE_SHA1=%s\n' "$1" > "$repo/release-certificate.env"; commit; }
release() { local keychain=$1; shift; RELEASE_KEYCHAIN=$keychain "$repo/build.sh" --release "$@"; }
use_path() { sed "s|PATH=/usr/bin:|PATH=$1/usr/bin:|" build.sh > "$repo/build.sh"; commit; }  # a release has a fixed PATH
# Asks for no password, unlike most commands of `security`.
is_locked() { swift -suppress-warnings - "$1" <<'S'
import Security
var keychain: SecKeychain?, status: SecKeychainStatus = 0
guard SecKeychainOpen(CommandLine.arguments[1], &keychain) == 0, SecKeychainGetStatus(keychain, &status) == 0 else { exit(2) }
exit(status & 1 == 0 ? 0 : 1)
S
}
app=$repo/build/release/Proofly.app
# A throwaway key for this copy, where the real one is in the repository
use_update_key() { sed -i '' "s|^UPDATE_PUBLIC_KEY=.*|UPDATE_PUBLIC_KEY=$1|" "$repo/update.env"; commit; }
use_update_key ""

# Keys
backup=$dir/keys/proofly-certificate.backup
update_backup=$dir/update/proofly-update-key.backup
output=$(printf '%s\n' "$password" "$password" | "$keys" create-certificate "$dir/keys" 2>&1) || fail "creating the certificate: $output"
output+=$(printf '%s\n' "$update_password" "$update_password" | "$keys" create-update-key "$dir/update" 2>&1) || fail "creating the update key: $output"
sum=$(shasum "$backup" "$update_backup")
stops "already exists" "an existing certificate is not replaced" "$keys" create-certificate "$dir/keys" < <(printf '%s\n' "$password" "$password")
stops "already exists" "an existing update key is not replaced" "$keys" create-update-key "$dir/update" < <(printf '%s\n' "$password" "$password")
[ "$sum" = "$(shasum "$backup" "$update_backup")" ] || fail "a backup changed"
stops "inside a Git repository" "keys are not saved in a repository" "$keys" create-certificate "$repo/scripts/keys" < <(printf '%s\n' "$password" "$password")
ln -s "$repo/scripts" "$dir/link"  # link/.. is the repository, not the folder of the link
stops "inside a Git repository" "a certificate is not saved there through a link" "$keys" create-certificate "$dir/link/../new" < <(printf '%s\n' "$password" "$password")
stops "inside a Git repository" "an update key is not saved there through a link" "$keys" create-update-key "$dir/link/../new" < <(printf '%s\n' "$password" "$password")
stops "at least 20" "short passwords are refused" "$keys" create-certificate "$dir/short" < <(printf 'short\nshort\n')
stops "different" "two different passwords are refused" "$keys" create-update-key "$dir/typo" < <(printf '%s\n' "$password" "$password.")
[ ! -e "$dir/short" ] && [ ! -e "$dir/typo" ] || fail "a refused password left files"

# As the guide tests the backup of the update key. Shows only the public key.
[ "$(printf '%s\n' "$update_password" | "$keys" update-key "$update_backup" | swift scripts/public-update-key.swift)" = "$(sed -n 's/^Public update key: *//p' "$dir/update/public.txt")" ] || fail "testing the backup of the update key"
ok "the backup of the update key can be tested without showing the key"
output=$(PATH=$dir/unwanted:$PATH "$keys" create-certificate "$dir/with-path" < <(printf '%s\n' "$password" "$password") 2>&1) || fail "creating a key uses programs from another folder: $output"
ok "keys are handled only with the programs of macOS"
for try in "--unknown|release.sh <certificate backup>" "--dry-run --change-update-key|release.sh <certificate backup>" "one two|Run this yourself in Terminal"; do
    # shellcheck disable=SC2086
    output=$(PATH=$dir/unwanted:$PATH scripts/release.sh ${try%%|*} 2>&1 < /dev/null) && fail "release.sh ${try%%|*} went on"
    case "$output" in *"used the wrong"*) fail "release.sh uses programs from another folder: $output" ;; *"${try#*|}"*) ;; *) fail "release.sh ${try%%|*}: $output" ;; esac
done
ok "a release starts only with the programs of macOS"
# Ctrl-\ while the keychain is being filled
if PASSWORD=$password scripts/release-test/terminal.exp "$keys" restore "$backup" "$dir/stopped.keychain-db" -- "Password of the certificate backup" "$password" "" "WAIT $dir/stopped.keychain-db" "" 'CTRL-\' > "$dir/log" 2>&1; then fail "restoring goes on after Ctrl-\\"; fi
grep -q "Stopped" "$dir/log" && grep -q "Removed the unfinished keychain" "$dir/log" && [ ! -e "$dir/stopped.keychain-db" ] && [ -z "$(ls "$dir/tmp" | grep '^proofly' || true)" ] || { cat "$dir/log"; ls "$dir/tmp"; fail "Ctrl-\\ leaves a keychain, or says nothing"; }
ok "Ctrl-\\ leaves no keychain, and says so"

# Restoring, each key while the backup of the other is missing
mv "$dir/update" "$dir/away"
output+=$(printf '%s\n' "$password" | "$keys" restore "$backup" "$dir/one.keychain-db" 2>&1) || fail "restoring: $output"
mv "$dir/away" "$dir/update"
mv "$dir/keys" "$dir/away"
update_key=$(printf '%s\n' "$update_password" | "$keys" update-key "$update_backup")
mv "$dir/away" "$dir/keys"
[ "$(printf '%s\n' "$update_key" | swift scripts/public-update-key.swift)" = "$(sed -n 's/^Public update key: *//p' "$dir/update/public.txt")" ] || fail "the update key does not match its public key"
ok "each key can be restored without the other"
stops "Wrong password" "the password of the update key does not open the certificate" "$keys" restore "$backup" "$dir/wrong.keychain-db" < <(printf '%s\n' "$update_password")
stops "Wrong password" "the password of the certificate does not open the update key" "$keys" update-key "$update_backup" < <(printf '%s\n' "$password")
stops "not a backup of the certificate" "the backups are not mixed up" "$keys" restore "$update_backup" "$dir/wrong.keychain-db" < <(printf '%s\n' "$update_password")
[ ! -e "$dir/wrong.keychain-db" ] || fail "a refused backup left a keychain"
stops "already exists" "an existing keychain is not replaced" "$keys" restore "$backup" "$dir/one.keychain-db" < <(printf '%s\n' "$password")
stops "inside a Git repository" "a keychain is not restored into a repository" "$keys" restore "$backup" "$repo/scripts/one.keychain-db" < <(printf '%s\n' "$password")
stops "inside a Git repository" "nor through a link" "$keys" restore "$backup" "$dir/link/../new.keychain-db" < <(printf '%s\n' "$password")
for name in one.keychain one.keychain-db one.backup one.p12; do git -C "$repo" check-ignore -q "$name" || fail "Git does not ignore $name"; done
ok "Git ignores keychains and backups"
case "$output" in *"$password"*|*"$update_password"*|*"$update_key"*|*"PRIVATE KEY"*) fail "a secret was printed" ;; esac
if grep -rqaF -e "$password" -e "$update_password" -e "$update_key" -e "PRIVATE KEY" "$dir/keys" "$dir/update" "$dir/one.keychain-db"; then fail "a secret is not encrypted"; fi
ok "no secret is printed or saved unencrypted"
# Attribute 0x10 of a key is "extractable". This lists attributes only, no keys.
key=$(security dump-keychain "$dir/one.keychain-db" | sed -n '/^class: 0x00000010/,/^keychain/p')
case "$key" in *"0x00000010 <uint32>=0x00000000"*) ;; *) fail "the key in the keychain can be exported" ;; esac
ok "the key in the keychain cannot be exported"

# What stops a release
certificate=$(sed -n 's/^Certificate SHA-1: *//p' "$dir/keys/public.txt")
version 0.8 8
stops "does not name the release certificate" "a release without an expected certificate stops" release "$dir/one.keychain-db"
CERTIFICATE_SHA1=$certificate stops "does not name the release certificate" "the environment does not replace it" release "$dir/one.keychain-db"
expect_certificate "$certificate"
stops "needs the release certificate" "a release without a keychain stops" release ""
SIGN_IDENTITY=- stops "needs the release certificate" "SIGN_IDENTITY does not replace it" release ""
printf '%s\n' "$password" "$password" | "$keys" create-certificate "$dir/other" > /dev/null
printf '%s\n' "$password" | "$keys" restore "$dir/other/proofly-certificate.backup" "$dir/other.keychain-db" > /dev/null
mkdir -p "$app"
stops "does not have the certificate $certificate" "another certificate with the same name is refused" release "$dir/other.keychain-db"
[ ! -e "$app" ] || fail "a refused release left an earlier app"
ok "a refused release leaves no earlier app"
echo "// changed" >> "$repo/Sources/Proofly/main.swift"
stops "only from committed files" "a release with a changed file stops" release "$dir/one.keychain-db"
git -C "$repo" checkout -q Sources
echo "// new" > "$repo/Sources/Proofly/Extra.swift"
stops "only from committed files" "a release with an extra file stops" release "$dir/one.keychain-db"
rm "$repo/Sources/Proofly/Extra.swift"
for flag in assume-unchanged skip-worktree; do
    git -C "$repo" update-index --$flag version.env
    printf 'VERSION=0.9\nBUILD=9\n' > "$repo/version.env"
    stops "told to ignore changes" "a release with a file marked $flag stops" release "$dir/one.keychain-db"
    git -C "$repo" update-index --no-$flag version.env
    printf 'VERSION=0.8\nBUILD=8\n' > "$repo/version.env"  # Git can miss a change of the same size within one second
done

stops "needs the public update key" "a release without the update key stops" release "$dir/one.keychain-db"
use_update_key c2hvcnQ=
stops "not a public update key" "a release with a malformed update key stops" release "$dir/one.keychain-db"
public_key=$(sed -n 's/^Public update key: *//p' "$dir/update/public.txt")
use_update_key "$public_key"
UPDATE_PUBLIC_KEY=$update_key stops "is not the key in update.env" "a release with another update key stops" release "$dir/one.keychain-db"
if refused=$(UPDATE_PUBLIC_KEY=$update_key release "$dir/one.keychain-db" 2>&1); then fail "it went on"; fi
case "$refused" in *"$update_key"*) fail "a refused update key was printed" ;; esac
stops "must start with https" "a test build with an unsafe feed address stops" release "$dir/one.keychain-db" --test-feed http://example.com/appcast.xml
# These must have no effect. The settings of the release are compared below.
export UPDATE_FEED=https://example.com/appcast.xml TEST=1 TEST_FEED=https://example.com/appcast.xml ProoflyTestBuild=true
[ ! -e "$app" ] || fail "a refused release left an app"
rm "$dir/one.keychain-db"  # locked by the refused releases
printf '%s\n' "$password" | "$keys" restore "$backup" "$dir/one.keychain-db" > /dev/null

# Two releases, the second with a restored certificate
"$repo/build.sh" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "ordinary build"; }
cp -R "$repo/build/Proofly.app" "$dir/adhoc.app"
archive=$(echo "$repo"/.build/llama-*.tar.gz)
cp "$archive" "$dir/archive"
# Two things that must not get into a release: an engine that is already unpacked, and a file that Git ignores and that cannot compile.
cp /usr/bin/true "${archive%.tar.gz}/llama-server"
git -C "$repo" add -f "${archive%.tar.gz}"
commit
echo "Sources/Proofly/Hidden.swift" >> "$repo/.git/info/exclude"
echo "this is not Swift" > "$repo/Sources/Proofly/Hidden.swift"
KEEP_UNLOCKED=1 release "$dir/one.keychain-db" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "release build"; }
if is_locked "$dir/one.keychain-db"; then fail "KEEP_UNLOCKED has no effect"; fi
mv "$app" "$dir/one.app"
# Copies of the release with another signature or other settings, for the disk image
sign_copy() {  # keychain, certificate, bundle ID, app
    plutil -replace CFBundleIdentifier -string "$3" "$4/Contents/Info.plist"
    ( . scripts/private-keychain-home.sh; trap remove_private_home EXIT; make_private_home "$1"; HOME=$PRIVATE_HOME codesign --force --sign "$2" "$4" 2>/dev/null )
}
for copy in other-id other-certificate test-build other-feed; do cp -R "$dir/one.app" "$dir/$copy.app"; done
sign_copy "$dir/one.keychain-db" "$certificate" io.github.ayudovin.proofly.other "$dir/other-id.app"
plutil -replace SUFeedURL -string https://example.com/appcast.xml "$dir/other-feed.app/Contents/Info.plist"
sign_copy "$dir/one.keychain-db" "$certificate" io.github.ayudovin.proofly "$dir/other-feed.app"
plutil -replace SUFeedURL -string https://example.com/appcast.xml "$dir/test-build.app/Contents/Info.plist"
plutil -insert ProoflyTestBuild -bool true "$dir/test-build.app/Contents/Info.plist"
sign_copy "$dir/one.keychain-db" "$certificate" io.github.ayudovin.proofly "$dir/test-build.app"
printf '%s\n' "$password" | "$keys" restore "$dir/other/proofly-certificate.backup" "$dir/another.keychain-db" > /dev/null
sign_copy "$dir/another.keychain-db" "$(sed -n 's/^Certificate SHA-1: *//p' "$dir/other/public.txt")" io.github.ayudovin.proofly "$dir/other-certificate.app"
for copy in other-id other-certificate test-build other-feed; do codesign --verify --deep --strict "$dir/$copy.app" || fail "the signature of $copy.app"; done
uuid() { otool -l "$1" | awk '$1 == "uuid" { print $2 }'; }
[ "$(uuid "$dir/one.app/Contents/Helpers/llama-server")" = "$(uuid "$dir/adhoc.app/Contents/Helpers/llama-server")" ] || fail "the release has the changed llama-server"
ok "a release takes nothing from earlier builds or ignored files"
rm "$dir/one.keychain-db"
printf '%s\n' "$password" | "$keys" restore "$backup" "$dir/two.keychain-db" > /dev/null
version 0.9 9
# Settings of a user that would hide origin, leave a file out of the build or stop a download, and a look at the folders that swift gets
mkdir -p "$dir/home/.config/git" "$dir/looks"
printf '[url "%s"]\n\tinsteadOf = %s\n' "$dir/missing" "$dir/origin" > "$dir/home/.gitconfig"
echo "assets export-ignore" > "$dir/home/.config/git/attributes"
echo "--no-such-option" > "$dir/home/.curlrc"
printf '#!/bin/sh\nprintf "%%s\\n" "$HOME" "$CFFIXED_USER_HOME" "$CLANG_MODULE_CACHE_PATH" "$xcrun_db" >> "%s"\nexec /usr/bin/swift "$@"\n' "$dir/swift-folders" > "$dir/looks/swift"
chmod +x "$dir/looks/swift"
use_path "$dir/looks:"
HOME=$dir/home SWIFT_EXEC=/usr/bin/false release "$dir/two.keychain-db" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "second release build, with settings and a variable that must have no effect"; }
[ -s "$dir/swift-folders" ] && ! grep -qvE "^$dir/tmp/+proofly-release\." "$dir/swift-folders" || fail "a release uses other caches: $(sort -u "$dir/swift-folders")"
use_path ""
ok "variables, settings and caches of the user do not change a release"
is_locked "$dir/two.keychain-db" || fail "a release leaves the keychain unlocked"
mv "$app" "$dir/two.app"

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

# On macOS 15, plutil writes its error to standard output.
setting() { local value; if value=$(plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null); then printf '%s' "$value"; fi; }
[ "$(setting "$dir/two.app" SUPublicEDKey)" = "$public_key" ] && [ "$(setting "$dir/two.app" SUFeedURL)" = "https://github.com/ayudovin/proofly/releases/latest/download/appcast.xml" ] ||
    fail "a release has no updates, or from another address"
[ -z "$(setting "$dir/two.app" ProoflyTestBuild)" ] || fail "a release is marked as a test build"
if grep -q "<key>SU" "$dir/adhoc.app/Contents/Info.plist"; then fail "a build without an update key has settings for updates"; fi
[ ! -e "$sparkle/XPCServices" ] && [ ! -e "$sparkle/Versions/B/XPCServices" ] || fail "Sparkle's XPC services are in the app"
paths=$(otool -l "$dir/two.app/Contents/MacOS/Proofly" | sed -n 's/^ *path \(.*\) (offset.*/\1/p' | LC_ALL=C sort | tr '\n' ' ')
# The folder of macOS is there only with some versions of Swift.
case "$paths" in "@executable_path/../Frameworks "|"/usr/lib/swift @executable_path/../Frameworks ") ;; *) fail "Proofly looks for libraries outside of the app: $paths" ;; esac
libraries=$(otool -L "$dir/two.app/Contents/MacOS/Proofly" | sed -n 's/^	\(.*\) (compat.*/\1/p' | grep -v '^/usr/lib/' | grep -v '^/System/Library/' || true)
[ "$libraries" = "@rpath/Sparkle.framework/Versions/B/Sparkle" ] || fail "Proofly loads other libraries than those of macOS and Sparkle: $libraries"
[ -s "$dir/two.app/Contents/Resources/Sparkle-LICENSE.txt" ] || fail "Sparkle's licence is missing"
ok "a release has the update key and the feed address, an ordinary build has neither, and variables change neither"
mkdir "$dir/feed"
ditto -ck --keepParent "$dir/two.app" "$dir/feed/two.zip"
stops "must hold Proofly.app" "a feed for an app with another name is refused" "$repo/scripts/make-feed.sh" "$dir/feed" https://example.com "$update_backup" < <(printf '%s\n' "$update_password")
mkdir "$dir/pack"
cp -R "$dir/two.app" "$dir/pack/Proofly.app"
rm "$dir/feed/two.zip"
ditto -ck --keepParent "$dir/pack/Proofly.app" "$dir/feed/Proofly.zip"
change_to() { sed -i '' "s|^UPDATE_KEY_CHANGE_FROM=.*|UPDATE_KEY_CHANGE_FROM=$1|" "$repo/update.env"; }
feed_stops() { stops "$1" "$2" "$repo/scripts/make-feed.sh" ${3:+"$3"} "$dir/feed" https://example.com "$update_backup" < <(printf '%s\n' "$update_password"); [ ! -e "$dir/feed/appcast.xml" ] || fail "$2: it left a feed"; }
feed_stops "does not change the update key" "the option to change the update key is refused in an ordinary release" --change-update-key
change_to "$(openssl rand -base64 32)"
feed_stops "needs --change-update-key" "a feed of a release with a new update key needs the option"
change_to "$public_key"
feed_stops "must be empty, the word lost, or another" "the new update key must be another one" --change-update-key
change_to ""
# Something changes while the password is typed.
after_prompt() { until compgen -G "$dir/tmp/proofly-keys.*" > /dev/null; do sleep 0.1; done; "$@"; printf '%s\n' "$update_password"; }
# Xcode sometimes opens a disk image in the temporary folder, so the same is done here.
mkdir "$dir/disk"; echo x > "$dir/disk/file"
hdiutil create -quiet -srcfolder "$dir/disk" "$dir/disk.dmg"
open_disk() { local place; place=$(ls -d "$dir"/tmp/proofly-feed.*)/mounts/one; mkdir -p "$place"; patiently hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$place" "$dir/disk.dmg"; }
change_tool() { open_disk; echo x >> "$(ls -d "$dir"/tmp/proofly-feed.*/build/artifacts/*/Sparkle/bin)/BinaryDelta"; }
stops "changed before they were used" "a tool that changed while the password is typed is not used" "$repo/scripts/make-feed.sh" "$dir/feed" https://example.com "$update_backup" < <(after_prompt change_tool)
if compgen -G "$dir/tmp/proofly-feed.*" > /dev/null; then fail "a disk image in the temporary folder keeps it from being deleted"; fi
ok "a disk image that was opened in the temporary folder is closed and deleted"
cp "$dir/feed/Proofly.zip" "$dir/Proofly.zip"
change_file() { echo x >> "$dir/feed/Proofly.zip"; }
stops "changed before they were used" "nor is an update file signed that changed" "$repo/scripts/make-feed.sh" "$dir/feed" https://example.com "$update_backup" < <(after_prompt change_file)
cp "$dir/Proofly.zip" "$dir/feed/Proofly.zip"
printf '%s\n' "$update_password" | PATH=$dir/unwanted:$PATH "$repo/scripts/make-feed.sh" "$dir/feed" https://example.com "$update_backup" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "making the feed of a release"; }
ok "a release gets a signed feed"

# The check in the README
check_copy() { sed -n 's/^ *\(codesign .*certificate leaf = .*\)/\1/p' README.md | sed "s|H\"[^\"]*\"|H\"$certificate\"|; s|/Applications/Proofly.app|$1|" | sh 2>&1; }
answer="This is Proofly, signed by the project"
[ "$(check_copy "$dir/two.app")" = "$answer" ] || fail "the check in the README refuses a release: $(check_copy "$dir/two.app")"
cp -R "$dir/two.app" "$dir/changed.app"
echo x >> "$dir/changed.app/Contents/Resources/AppIcon.icns"
for copy in changed other-id other-certificate adhoc; do case "$(check_copy "$dir/$copy.app" || true)" in *"$answer"*) fail "the check in the README accepts $copy.app" ;; esac; done
grep -q "&& echo \"$answer\"$" README.md || fail "the README has another answer"
(certificate=THE-FINGERPRINT; case "$(check_copy "$dir/two.app" || true)" in *"$answer"*) fail "the check accepts anything without a fingerprint" ;; esac) || exit 1
cp -R "$dir/two.app" "$dir/icon.app"
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$dir/icon.app"
case "$(check_copy "$dir/icon.app" || true)" in *"Finder information"*) ;; *) fail "Finder information gives another answer: $(check_copy "$dir/icon.app" || true)" ;; esac
ok "the check in the README accepts only an unchanged release with the right certificate"

# The disk image
image=$repo/scripts/make-disk-image.sh
disks_before=$(hdiutil info | grep -c '^/dev/' || true)
stops "not signed as Proofly" "an ad-hoc build gets no disk image" "$image" "$dir/adhoc.app" "$dir/adhoc.dmg"
stops "sealed resource" "a changed app gets no disk image" "$image" "$dir/changed.app" "$dir/changed.dmg"
stops "not signed as Proofly" "nor does one with another certificate" "$image" "$dir/other-certificate.app" "$dir/refused.dmg"
stops "not signed as Proofly" "nor one with another bundle ID" "$image" "$dir/other-id.app" "$dir/refused.dmg"
stops "is a test build" "nor a test build" "$image" "$dir/test-build.app" "$dir/refused.dmg"
stops "is not a test build for" "nor a test build for another address" "$image" --test-feed https://example.com/other.xml "$dir/test-build.app" "$dir/refused.dmg"
stops "is not a test build for" "a release is no test build" "$image" --test-feed https://example.com/appcast.xml "$dir/two.app" "$dir/refused.dmg"
stops "at another address" "nor one with another feed address" "$image" "$dir/other-feed.app" "$dir/refused.dmg"
stops "The app is version 0.8 (8)" "nor an old version" "$image" "$dir/one.app" "$dir/refused.dmg"
ln -s "$dir/two.app" "$dir/link.app"
stops "only a link" "nor a link" "$image" "$dir/link.app" "$dir/refused.dmg"
stops "only a link" "nor a link with a slash" "$image" "$dir/link.app/" "$dir/refused.dmg"
stops "must end in .dmg" "the name must end in .dmg" "$image" "$dir/two.app" "$dir/refused"
expect_certificate ""
stops "does not name the release certificate" "no disk image without an expected certificate" "$image" "$dir/two.app" "$dir/refused.dmg"
expect_certificate "$certificate"
use_update_key "$(openssl rand -base64 32)"
stops "another public update key" "nor with another update key" "$image" "$dir/two.app" "$dir/refused.dmg"
use_update_key "$public_key"
# Something goes wrong while the image is made. A copy of the script finds these programs first.
mkdir "$dir/wrong"
with_program() {  # name, what it does
    printf '#!/bin/sh\n%s\n' "$2" > "$dir/wrong/$1"
    chmod +x "$dir/wrong/$1"
    sed "s|^PATH=|PATH=$dir/wrong:|" scripts/make-disk-image.sh > "$image"
}
with_program cp '/bin/cp "$@" && echo x >> "$3/Contents/Resources/AppIcon.icns"'
PATH=$dir/wrong:$PATH stops "not signed as Proofly" "a change on the way into the image is found" "$image" "$dir/two.app" "$dir/refused.dmg"
with_program cp 'ln -s "$2" "$3"'
PATH=$dir/wrong:$PATH stops "only a link" "so is a link in the image" "$image" "$dir/two.app" "$dir/refused.dmg"
rm "$dir/wrong/cp"
with_program hdiutil 'if [ "$1" = create ]; then echo "create failed - No space left on device" >&2; exit 1; fi; exec /usr/bin/hdiutil "$@"'
PATH=$dir/wrong:$PATH stops "could not be made" "it says so if macOS cannot make the image" "$image" "$dir/two.app" "$dir/refused.dmg"
with_program hdiutil 'if [ ! -e "$0.$1" ]; then touch "$0.$1"; echo "$1 failed - Resource temporarily unavailable" >&2; exit 1; fi; exec /usr/bin/hdiutil "$@"'
PATH=$dir/wrong:$PATH "$image" "$dir/two.app" "$dir/second-try.dmg" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "a disk image at the second try"; }
ok "it tries again if macOS is busy"
cat > "$dir/lock.py" <<'P'
import fcntl, os, sys, time
file = open(sys.argv[1], "r+b")
fcntl.flock(file, fcntl.LOCK_EX)
child = os.fork()
if child: open(sys.argv[2], "w").write(str(child))
else: time.sleep(60)
P
with_program hdiutil '/usr/bin/hdiutil "$@" || exit; [ "$1" != create ] || { for file; do :; done; /usr/bin/python3 -I '"$dir/lock.py"' "$file" '"$dir/locks"' > /dev/null 2>&1; }'
PATH=$dir/wrong:$PATH "$image" "$dir/two.app" "$dir/locked.dmg" > "$dir/log" 2>&1 || { cat "$dir/log"; kill "$(cat "$dir/locks")"; fail "a disk image while the new file is locked"; }
kill "$(cat "$dir/locks")" || fail "the lock was gone before the disk image was finished"
ok "a lock that stays on the new file does not matter"
with_program hdiutil '[ "$1" != detach ] || exit 1; exec /usr/bin/hdiutil "$@"'
PATH=$dir/wrong:$PATH stops "could not be closed" "an image that cannot be closed is not finished" "$image" "$dir/two.app" "$dir/refused.dmg"
for open in "$dir"/tmp/proofly-image.*/open; do hdiutil detach -quiet -force "$open"; rm -rf "$(dirname "$open")"; done
[ ! -e "$dir/adhoc.dmg" ] && [ ! -e "$dir/changed.dmg" ] && [ ! -e "$dir/refused.dmg" ] && [ ! -e "$dir/refused" ] || fail "a refused app left a disk image"
cp scripts/make-disk-image.sh "$image"
# These programs must not be used.
for name in codesign hdiutil mktemp plutil cp mv; do printf '#!/bin/sh\nexit 1\n' > "$dir/wrong/$name"; chmod +x "$dir/wrong/$name"; done
PATH=$dir/wrong:$PATH "$image" "$dir/two.app" "$dir/Proofly.dmg" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "disk image"; }
sum=$(shasum "$dir/Proofly.dmg")
stops "already exists" "an existing disk image is not replaced" "$image" "$dir/two.app" "$dir/Proofly.dmg"
[ "$sum" = "$(shasum "$dir/Proofly.dmg")" ] || fail "the disk image changed"
mkdir "$dir/open"
patiently hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$dir/open" "$dir/Proofly.dmg"
contents=$(ls -A "$dir/open" | tr '\n' ' ') shortcut=$(readlink "$dir/open/Applications" || true)
code_hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
same=; if codesign --verify --deep --strict -R="$(requirement "$dir/two.app")" "$dir/open/Proofly.app" && [ "$(code_hash "$dir/open/Proofly.app")" = "$(code_hash "$dir/two.app")" ]; then same=1; fi
hdiutil detach -quiet "$dir/open" || { sleep 2; hdiutil detach -quiet -force "$dir/open"; } || fail "the disk image cannot be closed"
[ "$contents" = "Applications Proofly.app " ] && [ "$shortcut" = /Applications ] || fail "the disk image has: $contents, and the shortcut leads to $shortcut"
[ -n "$same" ] || fail "the app in the disk image is not the release"
[ "$disks_before" = "$(hdiutil info | grep -c '^/dev/' || true)" ] || fail "a disk image is still open"
mkdir "$dir/finished"
cp "$dir/Proofly.dmg" "$dir/finished/"
printf '%s\n' "$update_password" | "$repo/scripts/make-feed.sh" "$dir/finished" https://example.com "$update_backup" > "$dir/log" 2>&1 || { cat "$dir/log"; fail "the feed of the disk image"; }
PATH=$dir/unwanted:$PATH "$repo/scripts/check-release-files.sh" "$dir/finished" https://example.com > "$dir/log" 2>&1 || { cat "$dir/log"; fail "checking the finished files"; }
ok "finished files are checked only with the programs of macOS"
ok "the disk image has only the release and the shortcut to Applications, and opens and closes"

# Simulated systems. They only read the real settings.
mkdir "$dir/ignores" "$dir/changes"
printf '#!/bin/sh\nHOME="%s" exec /usr/bin/security "$@"\n' "$HOME" > "$dir/ignores/security"
printf '#!/bin/sh\n/usr/bin/security "$@"\n[ "$1 $HOME" != "list-keychains %s" ] || { echo x >> "%s"; wc -l < "%s"; }\n' "$HOME" "$dir/count" "$dir/count" > "$dir/changes/security"
chmod +x "$dir/ignores/security" "$dir/changes/security"
rm "$dir/two.keychain-db"
printf '%s\n' "$password" | "$keys" restore "$backup" "$dir/two.keychain-db" > /dev/null
use_path "$dir/ignores:"
stops "does not use the private keychain list" "a release stops if macOS ignores the private home" release "$dir/two.keychain-db"
is_locked "$dir/two.keychain-db" || fail "a failed release leaves the keychain unlocked"
ok "the keychain is locked after a release, also a failed one"
sed "s|PATH=/usr/bin:|PATH=$dir/ignores:/usr/bin:|" scripts/release-keys.sh > "$keys"
stops "does not use the private keychain list" "restoring stops too" "$keys" restore "$backup" "$dir/three.keychain-db" < <(printf '%s\n' "$password")
[ ! -e "$dir/three.keychain-db" ] || fail "a stopped script left a keychain"
cp scripts/release-keys.sh "$keys"
# The damaged archive ends this release early. The changed settings must be reported all the same.
echo x >> "$archive"
use_path "$dir/changes:"
stops "changed while this ran" "a release reports it if the real settings change" release "$dir/two.keychain-db"
use_path ""
stops "does not have the expected checksum" "a release stops if the llama.cpp archive was changed" release "$dir/two.keychain-db"
cp "$dir/archive" "$archive"

RELEASE_KEYCHAIN=$dir/two.keychain-db "$repo/build.sh" --release > "$dir/log" 2>&1 &
job=$!
for _ in $(seq 100); do if compgen -G "$dir/tmp/proofly-home.*" > /dev/null; then break; fi; sleep 0.1; done
compgen -G "$dir/tmp/proofly-home.*" > /dev/null || fail "the release did not start"
[ "$(stat -f %Lp "$dir"/tmp/proofly-home.*)" = 700 ] || fail "others can open the private home"
kill -TERM $job
if wait $job; then fail "an interrupted release goes on"; fi
[ ! -e "$app" ] && [ ! -e "$repo/build/release.unfinished" ] || fail "an interrupted release left an app"
[ -z "$(ls "$dir/tmp" | grep -E '^(proofly-.*|tmp)\.')" ] || fail "temporary folders remain: $(ls "$dir/tmp")"
cmp -s "$repo/build/Proofly.app/Contents/MacOS/Proofly" "$dir/adhoc.app/Contents/MacOS/Proofly" || fail "a release changed the ordinary build"
ok "releases do not touch the ordinary build"
ok "private homes are closed to others, and removed after success, failure and interruption"

[ "$before" = "$(keychain_settings || true)" ] || fail "the keychain or trust settings changed"
ok "the default keychain, the search list and the trust settings are unchanged"
