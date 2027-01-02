#!/bin/sh
# Puts a release build of Proofly into a disk image, with a shortcut to Applications and nothing else.
#
#   make-disk-image.sh [--test-feed <address>] <Proofly.app> <new file.dmg>
#
# Needs no key and asks nothing: `build.sh --release` has signed the app, and `make-feed.sh` signs the finished file for updates.
# The image itself gets no certificate. Neither macOS nor Sparkle would trust a self-signed one there.
# --test-feed is for test builds, and accepts only those with that address.
set -e
PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
export PATH LC_ALL
fail() { echo "$1" >&2; exit 1; }
usage() { sed -n '4s/^# *//p' "$0" >&2; exit 1; }
test_feed=
if [ "$1" = --test-feed ]; then test_feed=$2; [ -n "$test_feed" ] && [ $# = 4 ] || usage; shift 2; fi
[ $# = 2 ] && [ -d "$1" ] || usage
case "$2" in *.dmg) ;; *) fail "The name of the disk image must end in .dmg." ;; esac
[ ! -e "$2" ] && [ ! -L "$2" ] || fail "$2 already exists."
# Full paths. Without a slash at the end, a link is seen as one.
app=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
folder=$(cd "$(dirname "$2")" && pwd -P) || fail "The folder of $2 does not exist."
finished=$folder/$(basename "$2")
cd "$(dirname "$0")/.."
. ./scripts/version.sh
. ./scripts/update-settings.sh
. ./scripts/check-app.sh
check_app "$app" "$test_feed"

dir=$(mktemp -d "${TMPDIR:-/tmp}/proofly-image.XXXXXX")
image=$dir/Proofly.dmg  # gets its final name only when everything is checked
is_open() { [ -d "$dir/open" ] && [ "$(stat -f %d "$dir/open")" != "$(stat -f %d "$dir")" ]; }
clean() {
    status=$?
    if is_open && ! close_image; then echo "Could not close $dir/open." >&2; exit 1; fi
    rm -rf "$dir"
    exit $status
}
close_image() {
    for _ in 1 2 3 4 5; do
        if hdiutil detach -quiet "$dir/open"; then return; fi
        sleep 1  # macOS may still be looking at the new files
    done
    hdiutil detach -quiet -force "$dir/open"
}
three_times() {  # what it does, command. macOS can be busy with another disk image, or still look at the new files.
    what=$1; shift
    for _ in 1 2 3; do
        if "$@" < /dev/null > "$dir/log" 2>&1; then return; fi
        sleep 2
    done
    cat "$dir/log" >&2
    fail "The disk image could not be $what."
}
trap clean EXIT
trap 'exit 1' INT TERM HUP QUIT

mkdir "$dir/files" "$dir/open"
cp -R "$app" "$dir/files/Proofly.app"
ln -s /Applications "$dir/files/Applications"
three_times made hdiutil create -ov -volname Proofly -srcfolder "$dir/files" -fs APFS -format UDZO "$image"

# Look at what people will get. Opening it also compares the checksums.
three_times opened hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$dir/open" "$image"
[ "$(ls -A "$dir/open" | tr '\n' ' ')" = "Applications Proofly.app " ] || fail "The disk image has other files: $(ls -A "$dir/open")"
[ "$(readlink "$dir/open/Applications")" = /Applications ] || fail "The shortcut to Applications is wrong."
check_app "$dir/open/Proofly.app" "$test_feed"
close_image || fail "The disk image could not be closed after the check."
mv -n "$image" "$finished"
[ ! -e "$image" ] || fail "$finished appeared in the meantime. It was not replaced."
echo "Made $finished with version $VERSION ($BUILD)${test_feed:+, a TEST BUILD}, $(($(stat -f %z "$finished") / 1000000)) MB"
