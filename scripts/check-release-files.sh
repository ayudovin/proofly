#!/bin/sh
# Checks the finished files of a release, with no private key: the app inside the disk image, and the signatures of the disk image and
# of the feed for updates. Compares them with release-certificate.env, update.env and version.env next to this script, not with any saved checksum.
#
#   check-release-files.sh <folder with Proofly.dmg and appcast.xml> <address of that folder on the web>
set -e
fail() { echo "$1" >&2; exit 1; }
[ $# = 2 ] && [ -f "$1/Proofly.dmg" ] && [ -f "$1/appcast.xml" ] || { sed -n '5s/^# *//p' "$0" >&2; exit 1; }
folder=$(cd "$1" && pwd -P)
address=${2%/}
cd "$(dirname "$0")/.."
. ./scripts/version.sh
. ./scripts/update-settings.sh
certificate=$(value_of CERTIFICATE_SHA1 < release-certificate.env)
case "$certificate" in *[!0-9A-F]*) certificate= ;; ????????????????????????????????????????) ;; *) certificate= ;; esac
[ -n "$certificate" ] || fail "release-certificate.env does not name the release certificate yet, see docs/releasing.md."

temp=$(mktemp -d "${TMPDIR:-/tmp}/proofly-check.XXXXXX")
mkdir "$temp/image"
. ./scripts/new-caches.sh
use_new_caches "$temp/new-caches"
trap 'hdiutil detach -quiet "$temp/image" 2>/dev/null || hdiutil detach -quiet -force "$temp/image" 2>/dev/null || true; rm -rf "$temp"' EXIT
trap 'exit 1' INT TERM HUP
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$temp/image" "$folder/Proofly.dmg" < /dev/null || fail "The disk image cannot be opened."
app=$temp/image/Proofly.app
[ -d "$app" ] && [ ! -L "$app" ] || fail "The disk image has no Proofly.app."

requirement="identifier \"io.github.ayudovin.proofly\" and certificate leaf = H\"$certificate\""
codesign --verify --deep --strict -R="$requirement" "$app" 2>/dev/null || fail "The app in the disk image is not signed as Proofly with the release certificate, or was changed."
# What macOS remembers with the permission. It must stay the same in every release.
[ "$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^.*designated => //p' | tr 'a-f' 'A-F')" = "$(printf '%s' "$requirement" | tr 'a-f' 'A-F')" ] ||
    fail "The app in the disk image has another designated requirement."

sparkle=$app/Contents/Frameworks/Sparkle.framework
for program in "$app/Contents/MacOS/"* "$app/Contents/Helpers/"* "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do
    name=$(basename "$program")
    codesign --verify --strict -R="certificate leaf = H\"$certificate\"" "$program" 2>/dev/null || fail "$name is not signed with the release certificate."
    case "$(codesign -dv "$program" 2>&1)" in *"flags=0x10000(runtime)"*) ;; *) fail "$name does not have the hardened runtime." ;; esac
    entitlements=$(codesign -d --entitlements - --xml "$program" 2>/dev/null)
    [ -z "$entitlements" ] || entitlements=$(printf '%s' "$entitlements" | plutil -convert json -o - -)
    case "$name" in Proofly|llama-server) wanted='{"com.apple.security.cs.disable-library-validation":true}' ;; *) wanted= ;; esac
    [ "$entitlements" = "$wanted" ] || fail "$name has other entitlements than expected."
done

# On macOS 15, plutil writes its error to standard output.
setting() { if value=$(plutil -extract "$1" raw -o - "$app/Contents/Info.plist" 2>/dev/null); then printf '%s' "$value"; fi; }
[ "$(setting CFBundleShortVersionString) $(setting CFBundleVersion)" = "$VERSION $BUILD" ] || fail "The app in the disk image is not version $VERSION ($BUILD)."
[ -z "$(setting ProoflyTestBuild)" ] || fail "The app in the disk image is a test build. It must not be published."
[ "$(setting SUFeedURL)" = "$UPDATE_FEED" ] || fail "The app in the disk image looks for updates at another address than $UPDATE_FEED."
[ "$(setting SUPublicEDKey)" = "$UPDATE_PUBLIC_KEY" ] || fail "The app in the disk image has another public update key than update.env."
[ "$(setting SURequireSignedFeed) $(setting SUVerifyUpdateBeforeExtraction)" = "true true" ] || fail "The app in the disk image accepts updates without a signature."
swift scripts/check-feed.swift "$folder/appcast.xml" "$folder/Proofly.dmg" "$UPDATE_PUBLIC_KEY" "$address/Proofly.dmg" "$VERSION" "$BUILD" "$(setting LSMinimumSystemVersion)"
echo "The app, the disk image and the feed are signed with the release keys, version $VERSION ($BUILD)."
