#!/bin/sh
# Builds build/Proofly.app with llama.cpp inside. Needs only the Xcode Command Line Tools.
# The version and build number are in version.env.
# Set SIGN_IDENTITY to a code signing identity to keep the macOS permission across rebuilds.
# With --release, refuses a version that is not higher than the last release, and signs only with the release certificate
# from the keychain file in RELEASE_KEYCHAIN. See docs/releasing.md.
# Updates are on only with --release, with the key and the feed address in update.env.
# `--release --test-feed <address>` makes a test build that looks for updates at another address. It must not be published.
set -e
case "$RELEASE_KEYCHAIN" in ''|/*) ;; *) RELEASE_KEYCHAIN=$PWD/$RELEASE_KEYCHAIN ;; esac
cd "$(dirname "$0")"
[ "$(uname -m)" = arm64 ] || { echo "Proofly needs a Mac with Apple silicon." >&2; exit 1; }
. ./scripts/version.sh
TEST_FEED=
if [ "$1 $2 $#" = "--release --test-feed 3" ]; then
    TEST_FEED=$3
    set -- --release
    case "$TEST_FEED" in
        *[!A-Za-z0-9:/._-]*) echo "The test feed address may have only letters, digits and : / . _ -" >&2; exit 1 ;;
        https://?*|http://127.0.0.1:*) ;;
        *) echo "The test feed address must start with https://, or with http://127.0.0.1: for a server on this Mac." >&2; exit 1 ;;
    esac
fi
case "$*" in
    "")
        RELEASE=
        SIGN="${SIGN_IDENTITY:--}" ;;
    --release)
        RELEASE=1
        ./scripts/check-build-number.sh
        [ -f "$RELEASE_KEYCHAIN" ] || { echo "A release build needs the release certificate. Set RELEASE_KEYCHAIN to its keychain file, see docs/releasing.md." >&2; exit 1; }
        # The certificate is self-signed, so macOS lists it as not trusted. That is expected.
        SIGN=$(security find-identity -p codesigning "$RELEASE_KEYCHAIN" | sed -n 's/^ *[0-9]*) \([0-9A-F]*\) "Proofly Release".*/\1/p' | sort -u)
        case "$SIGN" in
            ????????????????????????????????????????) ;;
            *) echo "$RELEASE_KEYCHAIN must hold exactly one certificate named Proofly Release with its key." >&2; exit 1 ;;
        esac
        # A release that cannot update itself could never be repaired. The messages do not show the values: one could be a private key by mistake.
        . ./scripts/update-settings.sh
        # On macOS 15 and 26, codesign also needs the keychain in a search list. It gets a private one.
        . ./scripts/private-keychain-home.sh
        UNFINISHED=
        # A release that fails halfway must not leave an app that looks finished.
        trap '[ -z "$UNFINISHED" ] || rm -rf "$UNFINISHED"; remove_private_home || exit 1' EXIT
        trap 'exit 1' INT TERM HUP
        make_private_home "$RELEASE_KEYCHAIN"
        HOME="$PRIVATE_HOME" security find-identity -p codesigning | grep -q "$SIGN" ||
            { echo "macOS does not find the release certificate through the private keychain list." >&2; exit 1; } ;;
    *) echo "Usage: ./build.sh [--release [--test-feed <address>]]" >&2; exit 1 ;;
esac

# The official llama.cpp build, pinned by checksum. To update, change both values.
LLAMA=b13368
LLAMA_SHA256=615d610946ca893197d29d6fe4fced29db4a65aafc06c6883617902cdf8b066c
CACHE=.build/llama-$LLAMA
if [ ! -f "$CACHE/llama-server" ]; then
    mkdir -p .build
    curl -fL --retry 3 -o "$CACHE.tar.gz" "https://github.com/ggml-org/llama.cpp/releases/download/$LLAMA/llama-$LLAMA-bin-macos-arm64.tar.gz"
    echo "$LLAMA_SHA256  $CACHE.tar.gz" | shasum -a 256 -c -
    tar -xzf "$CACHE.tar.gz" -C .build
fi

swift build -c release --product Proofly
APP=build/Proofly.app
rm -rf "$APP"
UNFINISHED=$APP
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
# A self-signed certificate has no team, so these two programs need an exception. Nothing else gets it.
EXCEPTION=scripts/release.entitlements

# llama-server and only the libraries it loads.
for file in libllama-server-impl.dylib libllama-common.1.dylib libmtmd.1.dylib libllama.1.dylib \
    libggml.1.dylib libggml-base.1.dylib libggml-cpu.1.dylib libggml-blas.1.dylib libggml-metal.1.dylib libggml-rpc.1.dylib llama-server; do
    cp -L "$CACHE/$file" "$APP/Contents/Helpers/$file"
    if [ "$file" = llama-server ]; then
        list_libraries "$APP"/Contents/Helpers/*.dylib
        sign "$APP/Contents/Helpers/$file" "$EXCEPTION" "$LIBRARIES"
    else sign "$APP/Contents/Helpers/$file"; fi
done

# Sparkle's helper programs, then the framework around them.
for part in Versions/B/Autoupdate Versions/B/Updater.app .; do sign "$SPARKLE/$part"; done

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
list_libraries "$SPARKLE/Versions/B/Sparkle"
sign "$APP" "$EXCEPTION" "$LIBRARIES"
"$APP/Contents/Helpers/llama-server" --version >/dev/null 2>&1 || { echo "The bundled llama-server does not start." >&2; exit 1; }
if [ -n "$RELEASE" ]; then
    codesign --verify --deep --strict "$APP"
    # What macOS remembers with the permission. It must stay the same in every release.
    codesign --verify -R="identifier \"io.github.ayudovin.proofly\" and certificate leaf = H\"$SIGN\"" "$APP"
    remove_private_home
    UNFINISHED=
    echo "Signed with the certificate $SIGN"
fi
if [ -n "$TEST_FEED" ]; then echo "TEST BUILD, do not publish: updates from $TEST_FEED"
elif [ -n "$RELEASE" ]; then echo "Updates from $UPDATE_FEED"
else echo "Updates are off, as in every build without --release"; fi
echo "Built $APP $VERSION ($BUILD)"
