#!/bin/sh
# Makes the signed update feed for one release: writes appcast.xml next to the update file.
#
#   make-feed.sh [--test-feed <address>] <folder with only the update file> <address of that folder on the web> <update key backup>
#
# Asks for the password of the backup, or reads it from standard input if that is not a terminal. Everything else is checked and ready by then.
# The private key is never printed or saved.
# The update file is a disk image or a zip with Proofly inside. Opens it first, and stops unless installed copies could use it and
# it is signed with the certificate in release-certificate.env and looks for updates at the address in update.env. --test-feed is for test builds, and accepts only those with that address.
set -e
set +xva  # no tracing, which would print the key, and no automatic export to other programs
unset key
usage() { sed -n '4,9s/^# *//p' "$0" >&2; exit 1; }
fail() { echo "$1" >&2; exit 1; }
test_feed=
if [ "$1" = --test-feed ]; then test_feed=$2; [ -n "$test_feed" ] || usage; shift 2; fi
[ $# = 3 ] && [ -d "$1" ] || usage
[ -f "$3" ] || fail "There is no backup at $3."
backup=$(cd "$(dirname "$3")" && pwd -P)/$(basename "$3")
exec 3<&0 < /dev/null  # the password is only for release-keys.sh
folder=$(cd "$1" && pwd -P)
address=${2%/}/
cd "$(dirname "$0")/.."
. ./scripts/version.sh
. ./scripts/update-settings.sh
[ ! -e "$folder/appcast.xml" ] || fail "$folder/appcast.xml already exists."
RELEASE_CERTIFICATE=$(value_of CERTIFICATE_SHA1 < release-certificate.env)
case "$RELEASE_CERTIFICATE" in *[!0-9A-F]*) RELEASE_CERTIFICATE= ;; ????????????????????????????????????????) ;; *) RELEASE_CERTIFICATE= ;; esac
[ -n "$RELEASE_CERTIFICATE" ] || fail "release-certificate.env does not name the release certificate yet, see docs/releasing.md."

temp=$(mktemp -d "${TMPDIR:-/tmp}/proofly-feed.XXXXXX")
trap 'hdiutil detach -quiet "$temp/image" 2>/dev/null || true; rm -rf "$temp"' EXIT
trap 'exit 1' INT TERM HUP
[ "$(ls -A "$folder" | wc -l)" -eq 1 ] || fail "$folder must hold only the update file."
file=$folder/$(ls -A "$folder")
mkdir "$temp/image"
case "$file" in
    *.dmg) hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$temp/image" "$file" </dev/null || fail "The disk image cannot be opened." ;;
    *.zip) ditto -xk "$file" "$temp/image" || fail "The zip cannot be opened." ;;
    *) fail "The update file must be a disk image or a zip." ;;
esac
app=$temp/image/Proofly.app
[ -d "$app" ] && [ ! -L "$app" ] && [ "$(ls -d "$temp"/image/*.app | wc -l)" -eq 1 ] || fail "The update file must hold Proofly.app and no other app."
# On macOS 15, plutil writes its error to standard output.
setting() { if value=$(plutil -extract "$1" raw -o - "$app/Contents/Info.plist" 2>/dev/null); then printf '%s' "$value"; fi; }
codesign --verify --deep --strict -R="identifier \"io.github.ayudovin.proofly\" and certificate leaf = H\"$RELEASE_CERTIFICATE\"" "$app" 2>/dev/null &&
    [ "$(setting CFBundleIdentifier)" = io.github.ayudovin.proofly ] || fail "The app in the update file is not signed as Proofly with the release certificate."
[ "$(setting SUPublicEDKey)" = "$UPDATE_PUBLIC_KEY" ] || fail "The app in the update file has another public update key than update.env."
if [ -n "$test_feed" ]; then
    [ "$(setting ProoflyTestBuild) $(setting SUFeedURL)" = "true $test_feed" ] || fail "The app in the update file is not a test build for $test_feed."
else
    [ -z "$(setting ProoflyTestBuild)" ] || fail "The app in the update file is a test build. It must not be published."
    [ "$(setting SUFeedURL)" = "$UPDATE_FEED" ] || fail "The app in the update file looks for updates at another address than $UPDATE_FEED."
fi
version=$(setting CFBundleVersion) oldest=$(setting LSMinimumSystemVersion)
case "$file" in *.dmg) hdiutil detach -quiet "$temp/image" || fail "The disk image cannot be closed." ;; esac

# Sparkle's tools get the private key, so they come from a new folder, checked against the checksum in Package.swift.
. ./scripts/new-caches.sh
use_new_caches "$temp/new-caches"
swift package --scratch-path "$temp/build" resolve || fail "Sparkle's tools are not available."
tools=$(ls -d "$temp"/build/artifacts/*/Sparkle/bin | head -1)
[ -x "$tools/generate_appcast" ] || fail "Sparkle's tools are not available."
key=$(./scripts/release-keys.sh update-key "$backup" <&3 3<&-)
exec 3<&-
# generate_appcast compares the key with the one inside the app, and copies the app's bundle ID into the feed.
# It keeps unpacked apps in the user's caches, so it gets a folder of its own for them.
printf '%s\n' "$key" | CFFIXED_USER_HOME=$temp "$tools/generate_appcast" --ed-key-file - --maximum-deltas 0 --download-url-prefix "$address" "$folder"
unset key
for wanted in "<sparkle:bundleIdentifier>io.github.ayudovin.proofly<" "<sparkle:version>$version<" "<sparkle:minimumSystemVersion>$oldest<" \
    "url=\"$address" "sparkle:edSignature=" "sparkle-signatures"; do
    grep -qF -e "$wanted" "$folder/appcast.xml" || { rm -f "$folder/appcast.xml"; fail "The feed has no $wanted, so it was removed."; }
done
