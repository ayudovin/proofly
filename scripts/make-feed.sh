#!/bin/sh
# Makes the signed update feed for one release: writes appcast.xml next to the update file.
#
#   make-feed.sh <folder with only the update file> <address of that folder on the web> < private update key
#
# The key comes on standard input, for example from `release-keys.sh update-key <backup>`, and is never printed or saved.
# The update file is a disk image or a zip with Proofly inside. Run ./build.sh first, which gets Sparkle.
set -e
[ $# = 2 ] && [ -d "$1" ] && [ ! -t 0 ] || { sed -n '4,7s/^# *//p' "$0" >&2; exit 1; }
[ ! -e "$1/appcast.xml" ] || { echo "$1/appcast.xml already exists." >&2; exit 1; }
tools=$(ls -d "$(dirname "$0")"/../.build/artifacts/*/Sparkle/bin | head -1)
cache=$(mktemp -d)
trap 'rm -rf "$cache"' EXIT
trap 'exit 1' INT TERM HUP
# generate_appcast compares the key with the one inside the app, and copies the app's bundle ID into the feed.
# It keeps unpacked apps in the user's caches, so it gets a folder of its own for them.
CFFIXED_USER_HOME=$cache "$tools/generate_appcast" --ed-key-file - --maximum-deltas 0 --download-url-prefix "${2%/}/" "$1"
for wanted in "<sparkle:bundleIdentifier>" "<sparkle:minimumSystemVersion>" "sparkle:edSignature=" "sparkle-signatures"; do
    grep -q -e "$wanted" "$1/appcast.xml" || { echo "The feed has no $wanted, so Proofly would refuse it." >&2; rm -f "$1/appcast.xml"; exit 1; }
done
