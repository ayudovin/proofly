#!/bin/sh
# Builds build/Proofly.app with llama.cpp inside. Needs only the Xcode Command Line Tools.
# The version and build number are in version.env.
# Set SIGN_IDENTITY to a code signing identity to keep the macOS permission across rebuilds.
# With --release, builds build/release/Proofly.app from the last commit, in a new folder. Refuses a version that is not higher than
# the last release, uncommitted changes, and any certificate but the one in release-certificate.env. See docs/releasing.md.
# Updates are on only with --release, with the key and the feed address in update.env.
# With CERTIFICATE_BACKUP, a release asks for the password of that backup only when everything is built, and deletes the keychain after signing.
# `--release --test-feed <address>` makes a test build that looks for updates at another address. It must not be published.
set -e
case "$RELEASE_KEYCHAIN" in ''|/*) ;; *) RELEASE_KEYCHAIN=$PWD/$RELEASE_KEYCHAIN ;; esac
case "$CERTIFICATE_BACKUP" in ''|/*) ;; *) CERTIFICATE_BACKUP=$PWD/$CERTIFICATE_BACKUP ;; esac
cd "$(dirname "$0")"
ROOT=$PWD
# A release gets a small fixed environment, because variables such as SWIFT_EXEC change what is built. Git gets no settings from outside
# of this repository: its attributes, for example, can leave files out.
# With KEEP_UNLOCKED=1, a finished release leaves the keychain open for a next step, which must then lock it.
if [ "$1" = --release ]; then
    # Compared here, because the fixed environment drops it. Shown nowhere: it could be a private key by mistake.
    [ -z "$UPDATE_PUBLIC_KEY" ] || [ "$UPDATE_PUBLIC_KEY" = "$(sed -n 's/^UPDATE_PUBLIC_KEY=//p' update.env)" ] ||
        { rm -rf build/release; echo "UPDATE_PUBLIC_KEY is not the key in update.env. Only that one can be used." >&2; exit 1; }
    exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" SSH_AUTH_SOCK="$SSH_AUTH_SOCK" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1 XDG_CONFIG_HOME=/dev/null \
        RELEASE_KEYCHAIN="$RELEASE_KEYCHAIN" KEEP_UNLOCKED="$KEEP_UNLOCKED" CERTIFICATE_BACKUP="$CERTIFICATE_BACKUP" \
        /bin/sh "$ROOT/build.sh" --fixed-environment "$@"
fi
[ "$1" != --fixed-environment ] || shift
RELEASE=
APP=$ROOT/build/Proofly.app
TEST=
TEST_FEED=
if [ "$1 $2 $#" = "--release --test-feed 3" ]; then
    TEST=1
    TEST_FEED=$3
    set -- --release
fi
case "$*" in
    "") ;;
    --release)
        RELEASE=1
        APP=$ROOT/build/release.unfinished/Proofly.app  # moved to build/release at the very end
        rm -rf "$ROOT/build/release" "$ROOT/build/release.unfinished" ;;  # a refused release must not leave an earlier one
    *) echo "Usage: ./build.sh [--release [--test-feed <address>]]" >&2; exit 1 ;;
esac
if [ -n "$TEST" ]; then
    case "$TEST_FEED" in
        *[!A-Za-z0-9:/._-]*) echo "The test feed address may have only letters, digits and : / . _ -" >&2; exit 1 ;;
        https://?*|http://127.0.0.1:*) ;;
        *) echo "The test feed address must start with https://, or with http://127.0.0.1: for a server on this Mac." >&2; exit 1 ;;
    esac
fi
[ "$(uname -m)" = arm64 ] || { echo "Proofly needs a Mac with Apple silicon." >&2; exit 1; }
. ./scripts/version.sh

if [ -n "$RELEASE" ]; then
    . ./scripts/new-caches.sh
    SOURCE=$(mktemp -d "${TMPDIR:-/tmp}/proofly-release.XXXXXX")
    trap 'remove_with_caches "$SOURCE"' EXIT  # replaced below
    trap 'exit 1' INT TERM HUP QUIT
    use_new_caches "$SOURCE/.new-caches"  # also for the first call of git
    ./scripts/check-build-number.sh
    COMMIT=$(git rev-parse HEAD)
    changes=$(git status --porcelain --untracked-files=all)
    [ -z "$changes" ] || { printf 'A release is built only from committed files. Commit or remove these first:\n%s\n' "$changes" >&2; exit 1; }
    hidden=$(git ls-files -v | sed -n 's/^[a-zS] //p')
    [ -z "$hidden" ] || { printf 'Git is told to ignore changes in these files. Undo that with git update-index --no-assume-unchanged or --no-skip-worktree:\n%s\n' "$hidden" >&2; exit 1; }

    SIGN=$(git show "$COMMIT:release-certificate.env" | value_of CERTIFICATE_SHA1)
    case "$SIGN" in
        *[!0-9A-F]*) SIGN= ;;
        ????????????????????????????????????????) ;;
        *) SIGN= ;;
    esac
    [ -n "$SIGN" ] || { echo "release-certificate.env does not name the release certificate yet, so nothing can be released. See docs/releasing.md." >&2; exit 1; }
    has_certificate() {  # The certificate is self-signed, so macOS lists it as not trusted. That is expected.
        security find-identity -p codesigning "$RELEASE_KEYCHAIN" | grep -q " $SIGN " ||
            { echo "$RELEASE_KEYCHAIN does not have the certificate $SIGN from release-certificate.env." >&2; exit 1; }
    }
    if [ -n "$CERTIFICATE_BACKUP" ]; then
        [ -f "$CERTIFICATE_BACKUP" ] || { echo "There is no backup at $CERTIFICATE_BACKUP." >&2; exit 1; }
        [ -n "$RELEASE_KEYCHAIN" ] && [ ! -e "$RELEASE_KEYCHAIN" ] && [ ! -L "$RELEASE_KEYCHAIN" ] ||
            { echo "With CERTIFICATE_BACKUP, RELEASE_KEYCHAIN must name a new file." >&2; exit 1; }
        exec 4<&0 < /dev/null  # the password is only for release-keys.sh
    else
        [ -f "$RELEASE_KEYCHAIN" ] || { echo "A release build needs the release certificate. Set RELEASE_KEYCHAIN to its keychain file, see docs/releasing.md." >&2; exit 1; }
        has_certificate
    fi

    . ./scripts/private-keychain-home.sh
    UNLOCKED=1
    lock_keychain() {  # and delete it, if this script made it
        [ -n "$UNLOCKED" ] || return 0
        UNLOCKED=
        if [ -z "$CERTIFICATE_BACKUP" ]; then
            security lock-keychain "$RELEASE_KEYCHAIN" || { echo "Could not lock $RELEASE_KEYCHAIN. Delete it." >&2; return 1; }
        elif [ -e "$RELEASE_KEYCHAIN" ]; then
            security lock-keychain "$RELEASE_KEYCHAIN" 2>/dev/null || true
            rm -f "$RELEASE_KEYCHAIN" || { echo "Could not delete $RELEASE_KEYCHAIN. Delete it." >&2; return 1; }
        fi
    }
    clean() {
        cd "$ROOT"
        failed=
        lock_keychain || failed=1
        remove_with_caches "$SOURCE" || failed=1
        rm -rf "$ROOT/build/release.unfinished"
        remove_private_home || failed=1
        [ -z "$failed" ] || exit 1
    }
    trap clean EXIT
    trap 'exit 1' INT TERM HUP QUIT
    list_keychain() {  # On macOS 15 and 26, codesign also needs the keychain in a search list. It gets a private one.
        make_private_home "$RELEASE_KEYCHAIN"
        HOME="$PRIVATE_HOME" security find-identity -p codesigning | grep -q " $SIGN " ||
            { echo "macOS does not find the release certificate through the private keychain list." >&2; exit 1; }
    }
    [ -n "$CERTIFICATE_BACKUP" ] || list_keychain

    # Only committed files, and nothing from earlier builds. Ignored files stay out too.
    git archive --output="$SOURCE/source.tar" "$COMMIT"
    tar -xf "$SOURCE/source.tar" -C "$SOURCE"
    cd "$SOURCE"
    rm -rf .build  # everything in it is made new
    # A release that cannot update itself could never be repaired. The messages do not show the values: one could be a private key by mistake.
    . ./scripts/update-settings.sh
else
    SIGN="${SIGN_IDENTITY:--}"
fi

# The official llama.cpp build, pinned by checksum. To update, change both values.
LLAMA=b13368
LLAMA_SHA256=615d610946ca893197d29d6fe4fced29db4a65aafc06c6883617902cdf8b066c
CACHE=.build/llama-$LLAMA
ARCHIVE=$ROOT/$CACHE.tar.gz
if [ -n "$RELEASE" ] || [ ! -f "$CACHE/llama-server" ]; then
    mkdir -p .build "$ROOT/.build"
    if [ ! -f "$ARCHIVE" ]; then
        curl -q -fL --retry 3 -o "$ARCHIVE.part" "https://github.com/ggml-org/llama.cpp/releases/download/$LLAMA/llama-$LLAMA-bin-macos-arm64.tar.gz"
        mv "$ARCHIVE.part" "$ARCHIVE"
    fi
    # Check the same copy that is unpacked.
    [ -z "$RELEASE" ] || cp "$ARCHIVE" "$CACHE.tar.gz"
    echo "$LLAMA_SHA256  $CACHE.tar.gz" | shasum -a 256 -c - ||
        { echo "$ARCHIVE does not have the expected checksum. Delete it and try again." >&2; exit 1; }
    tar -xzf "$CACHE.tar.gz" -C .build
fi

swift build -c release --product Proofly
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
BIN=$(swift build -c release --show-bin-path)
cp "$BIN/Proofly" "$APP/Contents/MacOS/Proofly"
# The app loads Sparkle only from inside itself, not from the build folder that Swift adds for programs started there.
otool -l "$APP/Contents/MacOS/Proofly" | awk '/LC_RPATH/ { found = 1 } found && $1 == "path" { sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; found = 0 }' |
    while IFS= read -r path; do
        case "$path" in @executable_path/../Frameworks|/usr/lib/swift) ;; *) install_name_tool -delete_rpath "$path" "$APP/Contents/MacOS/Proofly" 2>/dev/null ;; esac
    done
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$CACHE/LICENSE" "$APP/Contents/Resources/llama.cpp-LICENSE.txt"
# Sparkle, without its XPC services, which only sandboxed apps need, and without the parts for developers.
# Package.swift has its version and checksum.
SPARKLE=$APP/Contents/Frameworks/Sparkle.framework
mkdir "$APP/Contents/Frameworks"
cp -R "$BIN/Sparkle.framework" "$SPARKLE"
for part in XPCServices Headers PrivateHeaders Modules; do rm -rf "${SPARKLE:?}/$part" "$SPARKLE/Versions/B/$part"; done
cp "$(ls -d .build/artifacts/*/Sparkle | head -1)/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"

# llama-server and only the libraries it loads.
HELPERS="libllama-server-impl.dylib libllama-common.1.dylib libmtmd.1.dylib libllama.1.dylib libggml.1.dylib libggml-base.1.dylib
    libggml-cpu.1.dylib libggml-blas.1.dylib libggml-metal.1.dylib libggml-rpc.1.dylib llama-server"
for file in $HELPERS; do cp -L "$CACHE/$file" "$APP/Contents/Helpers/$file"; done

# UpdateRules.swift switches updates off unless all of these are there.
UPDATES=
[ -z "$RELEASE" ] || UPDATES="<key>SUPublicEDKey</key><string>$UPDATE_PUBLIC_KEY</string>
<key>SUFeedURL</key><string>${TEST_FEED:-$UPDATE_FEED}</string>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SURequireSignedFeed</key><true/>
<key>SURequireFeedBundleIdentifier</key><true/>
<key>SUSignedFeedFailureExpirationInterval</key><integer>0</integer>
<key>SUAllowsAutomaticUpdates</key><false/>
<key>SUAllowsPackageUpdates</key><false/>
"
[ -z "$TEST_FEED" ] || UPDATES="$UPDATES<key>ProoflyTestBuild</key><true/>
"

cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.ayudovin.proofly</string>
<key>CFBundleName</key><string>Proofly</string>
<key>CFBundleExecutable</key><string>Proofly</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
$UPDATES</dict></plist>
P

# Everything is in place, and only signing follows. The key is opened now, and nothing may have changed while the password was typed.
if [ -n "$CERTIFICATE_BACKUP" ]; then
    unsigned_files() {  # content and rights
        find "$APP" scripts/release.entitlements -type f -exec shasum -a 256 {} +
        find "$APP" scripts/release.entitlements -exec stat -f '%Sp %N %Y' {} +
    }
    unsigned=$(unsigned_files)
    ./scripts/release-keys.sh restore "$CERTIFICATE_BACKUP" "$RELEASE_KEYCHAIN" <&4 4<&- > /dev/null  # it tells how to delete the keychain, which happens here
    exec 4<&-
    echo "Opened the certificate. Signing."
    [ "$unsigned" = "$(unsigned_files)" ] || { echo "The built app changed before it was signed." >&2; exit 1; }
    has_certificate
    list_keychain
fi

# Each program loads only the libraries that were signed with it, and those of macOS. This makes the list for `sign`.
LIBRARIES=.build/libraries.plist
list_libraries() {  # the signed libraries
    plutil -create xml1 "$LIBRARIES"
    plutil -insert cdhash -dictionary "$LIBRARIES"
    plutil -insert 'cdhash.$in' -array "$LIBRARIES"
    for library in "$@"; do
        for arch in $(lipo -archs "$library"); do
            hash=$(codesign -dvvv --arch "$arch" "$library" 2>&1 | sed -n 's/^CDHash=//p')
            [ ${#hash} = 40 ] || { echo "$library has no signature." >&2; exit 1; }
            plutil -insert 'cdhash.$in' -data "$(printf '%s' "$hash" | xxd -r -p | base64)" -append "$LIBRARIES"
        done
    done
}
sign() {  # file, entitlements for a release, list of libraries
    if [ -z "$RELEASE" ]; then codesign --force --sign "$SIGN" ${3:+--library-constraint "$3"} "$1"; return; fi
    HOME="$PRIVATE_HOME" codesign --force --sign "$SIGN" --keychain "$RELEASE_KEYCHAIN" --options runtime --timestamp=none ${2:+--entitlements "$2"} ${3:+--library-constraint "$3"} "$1"
}
# With the hardened runtime, a program loads only libraries from Apple or from its own team.
# A self-signed certificate has no team, so llama-server needs an exception for its own libraries, and Proofly for Sparkle.
# Nothing else gets it. Both also get the list of the libraries that were signed with them.
EXCEPTION=scripts/release.entitlements

for file in $HELPERS; do
    if [ "$file" = llama-server ]; then
        list_libraries "$APP"/Contents/Helpers/*.dylib
        sign "$APP/Contents/Helpers/$file" "$EXCEPTION" "$LIBRARIES"
    else sign "$APP/Contents/Helpers/$file"; fi
done

# Sparkle's helper programs, then the framework around them.
for part in Versions/B/Autoupdate Versions/B/Updater.app .; do sign "$SPARKLE/$part"; done

list_libraries "$SPARKLE/Versions/B/Sparkle"
sign "$APP" "$EXCEPTION" "$LIBRARIES"
"$APP/Contents/Helpers/llama-server" --version >/dev/null 2>&1 || { echo "The bundled llama-server does not start." >&2; exit 1; }
if [ -n "$RELEASE" ]; then
    codesign --verify --deep --strict "$APP"
    # What macOS remembers with the permission. It must stay the same in every release.
    codesign --verify -R="identifier \"io.github.ayudovin.proofly\" and certificate leaf = H\"$SIGN\"" "$APP"
    remove_private_home
    if [ -n "$KEEP_UNLOCKED" ]; then UNLOCKED=; else lock_keychain; fi
    mv "$ROOT/build/release.unfinished" "$ROOT/build/release"
    APP=$ROOT/build/release/Proofly.app
    echo "Signed with the certificate $SIGN, built from $COMMIT"
fi
if [ -n "$TEST_FEED" ]; then echo "TEST BUILD, do not publish: updates from $TEST_FEED"
elif [ -n "$RELEASE" ]; then echo "Updates from $UPDATE_FEED"
else echo "Updates are off, as in every build without --release"; fi
echo "Built ${APP#"$ROOT/"} $VERSION ($BUILD)"
