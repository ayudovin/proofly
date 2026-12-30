#!/bin/sh
# Puts a release build of Proofly into a disk image, with a shortcut to Applications and nothing else.
#
#   make-disk-image.sh <Proofly.app> <new file.dmg>
#
# Needs no key and asks nothing: `build.sh --release` has signed the app, and `make-feed.sh` signs the finished file for updates.
# The image itself gets no certificate. Neither macOS nor Sparkle would trust a self-signed one there.
set -e
[ $# = 2 ] && [ -d "$1" ] || { sed -n '4p' "$0" | sed 's/^# *//' >&2; exit 1; }
[ ! -e "$2" ] || { echo "$2 already exists." >&2; exit 1; }
certificate=$(sed -n 's/^CERTIFICATE_SHA1=//p' "$(dirname "$0")/../release-certificate.env")
[ ${#certificate} = 40 ] || { echo "release-certificate.env does not name the release certificate yet, see docs/releasing.md." >&2; exit 1; }
check_app() {  # the same as in build.sh and make-feed.sh
    codesign --verify --deep --strict -R="identifier \"io.github.ayudovin.proofly\" and certificate leaf = H\"$certificate\"" "$1" ||
        { echo "$1 is not signed as Proofly with the release certificate. Build it with ./build.sh --release." >&2; return 1; }
}
check_app "$1"

dir=$(mktemp -d)
finished=
is_open() { [ -d "$dir/open" ] && [ "$(stat -f %d "$dir/open")" != "$(stat -f %d "$dir")" ]; }
clean() {
    status=$?
    if is_open && ! close_image; then echo "Could not close $dir/open." >&2; exit 1; fi
    rm -rf "$dir"
    [ -n "$finished" ] || rm -f "$2"
    exit $status
}
close_image() {
    for _ in 1 2 3 4 5; do
        if hdiutil detach -quiet "$dir/open"; then return; fi
        sleep 1  # macOS may still be looking at the new files
    done
    hdiutil detach -quiet -force "$dir/open"
}
trap 'clean "$@"' EXIT
trap 'exit 1' INT TERM HUP

mkdir "$dir/files" "$dir/open"
cp -R "$1" "$dir/files/Proofly.app"
ln -s /Applications "$dir/files/Applications"
hdiutil create -quiet -volname Proofly -srcfolder "$dir/files" -fs APFS -format UDZO "$2"

# Look at what people will get. Opening it also compares the checksums.
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$dir/open" "$2" < /dev/null
[ "$(ls -A "$dir/open" | tr '\n' ' ')" = "Applications Proofly.app " ] || { echo "The disk image has other files: $(ls -A "$dir/open")" >&2; exit 1; }
[ "$(readlink "$dir/open/Applications")" = /Applications ] || { echo "The shortcut to Applications is wrong." >&2; exit 1; }
check_app "$dir/open/Proofly.app"
close_image
finished=1
echo "Made $2, $(($(stat -f %z "$2") / 1000000)) MB"
