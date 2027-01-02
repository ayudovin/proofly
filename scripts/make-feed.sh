#!/bin/sh
# Makes the signed update feed for one release: writes appcast.xml next to the update file.
#
#   make-feed.sh [--test-feed <address>] [--change-update-key] <folder with only the update file> <address of that folder on the web> <update key backup>
#
# Asks for the password of the backup, or reads it from standard input if that is not a terminal. Everything else is checked and ready by then.
# The private key is never printed or saved.
# The update file is a disk image or a zip with Proofly inside. Opens it first, and stops unless installed copies could use it and
# it is signed with the certificate in release-certificate.env and looks for updates at the address in update.env. --test-feed is for test builds, and accepts only those with that address.
# --change-update-key is for the one release that changes the update key, and needs the backup of the old one. update.env must name both keys.
set -e
PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
export PATH LC_ALL
set +xva  # no tracing, which would print the key, and no automatic export to other programs
unset key
usage() { sed -n '4,10s/^# *//p' "$0" >&2; exit 1; }
fail() { echo "$1" >&2; exit 1; }
test_feed=
if [ "$1" = --test-feed ]; then test_feed=$2; [ -n "$test_feed" ] || usage; shift 2; fi
change=
if [ "$1" = --change-update-key ]; then change=1; shift; fi
[ $# = 3 ] && [ -d "$1" ] || usage
[ -f "$3" ] || fail "There is no backup at $3."
backup=$(cd "$(dirname "$3")" && pwd -P)/$(basename "$3")
exec 3<&0 < /dev/null  # the password is only for release-keys.sh
folder=$(cd "$1" && pwd -P)
address=${2%/}/
cd "$(dirname "$0")/.."
. ./scripts/version.sh
. ./scripts/update-settings.sh
if [ -n "$change" ]; then [ -n "$UPDATE_KEY_CHANGE" ] || fail "UPDATE_KEY_CHANGE_FROM in update.env is empty, so this release does not change the update key."
else [ -z "$UPDATE_KEY_CHANGE" ] || fail "update.env changes the update key. That needs --change-update-key, see docs/releasing.md."; fi
[ ! -e "$folder/appcast.xml" ] || fail "$folder/appcast.xml already exists."
. ./scripts/check-app.sh
. ./scripts/patiently.sh

temp=$(mktemp -d "${TMPDIR:-/tmp}/proofly-feed.XXXXXX")
. ./scripts/new-caches.sh
trap 'hdiutil detach -quiet "$temp/image" 2>/dev/null || true; remove_with_caches "$temp"' EXIT
trap 'exit 1' INT TERM HUP QUIT
[ "$(ls -A "$folder" | wc -l)" -eq 1 ] || fail "$folder must hold only the update file."
file=$folder/$(ls -A "$folder")
mkdir "$temp/image"
case "$file" in
    *.dmg) patiently hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$temp/image" "$file" || fail "The disk image cannot be opened." ;;
    *.zip) ditto -xk "$file" "$temp/image" || fail "The zip cannot be opened." ;;
    *) fail "The update file must be a disk image or a zip." ;;
esac
app=$temp/image/Proofly.app
[ -d "$app" ] && [ ! -L "$app" ] && [ "$(ls -d "$temp"/image/*.app | wc -l)" -eq 1 ] || fail "The update file must hold Proofly.app and no other app."
check_app "$app" "$test_feed"
oldest=$(setting "$app" LSMinimumSystemVersion)
case "$file" in *.dmg) hdiutil detach -quiet "$temp/image" || { sleep 2; hdiutil detach -quiet -force "$temp/image"; } || fail "The disk image cannot be closed." ;; esac

# Sparkle's tools get the private key, so they come from a new folder, checked against the checksum in Package.swift.
use_new_caches "$temp/new-caches"
swift package --scratch-path "$temp/build" resolve || fail "Sparkle's tools are not available."
tools=$(ls -d "$temp"/build/artifacts/*/Sparkle/bin | head -1)
[ -x "$tools/generate_appcast" ] || fail "Sparkle's tools are not available."
openssl rand -base64 32 | swift scripts/public-update-key.swift > /dev/null  # fills the caches, so that the real key is needed only for a moment
sums() { find "$temp/build/artifacts" "$file" -type f -exec shasum -a 256 {} + | sort; }
ready=$(sums)
key=$(./scripts/release-keys.sh update-key "$backup" <&3 3<&-)
exec 3<&-
[ "$(sums)" = "$ready" ] || fail "The update file or Sparkle's tools changed before they were used."
# generate_appcast compares the key with the one inside the app, and copies the app's bundle ID into the feed.
# It keeps unpacked apps in the user's caches, so it gets a folder of its own for them.
printf '%s\n' "$key" | CFFIXED_USER_HOME=$temp "$tools/generate_appcast" --ed-key-file - --maximum-deltas 0 --download-url-prefix "$address" "$folder"
if [ "$FEED_KEY" != "$UPDATE_PUBLIC_KEY" ]; then
    # generate_appcast signs the feed, but not an update file whose app has another key. So this adds that signature, and signs the feed again.
    signature=$(printf '%s\n' "$key" | "$tools/sign_update" --ed-key-file - -p "$file")
    case "$signature" in ""|*[!A-Za-z0-9+/=]*) rm -f "$folder/appcast.xml"; fail "The update file could not be signed." ;; esac
    sed -e "s|<enclosure |<enclosure sparkle:edSignature=\"$signature\" |" -e '/<!-- sparkle-signatures:/{' -e 's/<!-- .*//' -e q -e '}' "$folder/appcast.xml" > "$temp/appcast.xml"
    printf '%s\n' "$key" | "$tools/sign_update" --ed-key-file - "$temp/appcast.xml" > /dev/null
    cp "$temp/appcast.xml" "$folder/appcast.xml"
fi
unset key
for wanted in "<sparkle:bundleIdentifier>io.github.ayudovin.proofly<" "<sparkle:version>$BUILD<" "<sparkle:minimumSystemVersion>$oldest<" \
    "url=\"$address" "sparkle:edSignature=" "sparkle-signatures"; do
    grep -qF -e "$wanted" "$folder/appcast.xml" || { rm -f "$folder/appcast.xml"; fail "The feed has no $wanted, so it was removed."; }
done
if [ -n "$change" ]; then
    swift scripts/check-feed.swift "$folder/appcast.xml" "$file" "$FEED_KEY" "$address$(basename "$file")" "$VERSION" "$BUILD" "$oldest" ||
        { rm -f "$folder/appcast.xml"; fail "This is not the backup of the key that installed copies expect, so the feed was removed."; }
fi
