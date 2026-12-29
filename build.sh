#!/bin/sh
# Builds build/Proofly.app with llama.cpp inside. Needs only the Xcode Command Line Tools.
# The version and build number are in version.env.
# Set SIGN_IDENTITY to a code signing identity to keep the macOS permission across rebuilds.
# With --release, builds build/release/Proofly.app from the last commit, in a new folder. Refuses a version that is not higher than
# the last release, uncommitted changes, and any certificate but the one in release-certificate.env. See docs/releasing.md.
set -e
case "$RELEASE_KEYCHAIN" in ''|/*) ;; *) RELEASE_KEYCHAIN=$PWD/$RELEASE_KEYCHAIN ;; esac
cd "$(dirname "$0")"
ROOT=$PWD
# A release gets a small fixed environment, because variables such as SWIFT_EXEC change what is built.
# With KEEP_UNLOCKED=1, a finished release leaves the keychain open for a next step, which must then lock it.
if [ "$1" = --release ]; then
    exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" SSH_AUTH_SOCK="$SSH_AUTH_SOCK" \
        RELEASE_KEYCHAIN="$RELEASE_KEYCHAIN" KEEP_UNLOCKED="$KEEP_UNLOCKED" \
        /bin/sh "$ROOT/build.sh" --fixed-environment "$@"
fi
[ "$1" != --fixed-environment ] || shift
RELEASE=
APP=$ROOT/build/Proofly.app
case "$*" in
    "") ;;
    --release)
        RELEASE=1
        APP=$ROOT/build/release.unfinished/Proofly.app  # moved to build/release at the very end
        rm -rf "$ROOT/build/release" "$ROOT/build/release.unfinished" ;;  # a refused release must not leave an earlier one
    *) echo "Usage: ./build.sh [--release]" >&2; exit 1 ;;
esac
[ "$(uname -m)" = arm64 ] || { echo "Proofly needs a Mac with Apple silicon." >&2; exit 1; }
. ./scripts/version.sh

if [ -n "$RELEASE" ]; then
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
    [ -f "$RELEASE_KEYCHAIN" ] || { echo "A release build needs the release certificate. Set RELEASE_KEYCHAIN to its keychain file, see docs/releasing.md." >&2; exit 1; }
    # The certificate is self-signed, so macOS lists it as not trusted. That is expected.
    security find-identity -p codesigning "$RELEASE_KEYCHAIN" | grep -q " $SIGN " ||
        { echo "$RELEASE_KEYCHAIN does not have the certificate $SIGN from release-certificate.env." >&2; exit 1; }

    . ./scripts/private-keychain-home.sh
    SOURCE=
    UNLOCKED=1
    lock_keychain() {
        [ -n "$UNLOCKED" ] || return 0
        UNLOCKED=
        security lock-keychain "$RELEASE_KEYCHAIN" || { echo "Could not lock $RELEASE_KEYCHAIN. Delete it." >&2; return 1; }
    }
    clean() {
        cd "$ROOT"
        failed=
        lock_keychain || failed=1
        [ -z "$SOURCE" ] || rm -rf "$SOURCE"
        rm -rf "$ROOT/build/release.unfinished"
        remove_private_home || failed=1
        [ -z "$failed" ] || exit 1
    }
    trap clean EXIT
    trap 'exit 1' INT TERM HUP
    # On macOS 15 and 26, codesign also needs the keychain in a search list. It gets a private one.
    make_private_home "$RELEASE_KEYCHAIN"
    HOME="$PRIVATE_HOME" security find-identity -p codesigning | grep -q " $SIGN " ||
        { echo "macOS does not find the release certificate through the private keychain list." >&2; exit 1; }

    # Only committed files, and nothing from earlier builds. Ignored files stay out too.
    SOURCE=$(mktemp -d "${TMPDIR:-/tmp}/proofly-release.XXXXXX")
    git archive --output="$SOURCE/source.tar" "$COMMIT"
    tar -xf "$SOURCE/source.tar" -C "$SOURCE"
    cd "$SOURCE"
    rm -rf .build  # everything in it is made new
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
        curl -fL --retry 3 -o "$ARCHIVE.part" "https://github.com/ggml-org/llama.cpp/releases/download/$LLAMA/llama-$LLAMA-bin-macos-arm64.tar.gz"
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
cp "$(swift build -c release --show-bin-path)/Proofly" "$APP/Contents/MacOS/Proofly"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$CACHE/LICENSE" "$APP/Contents/Resources/llama.cpp-LICENSE.txt"

sign() {  # file, entitlements for a release
    if [ -z "$RELEASE" ]; then codesign --force --sign "$SIGN" "$1"; return; fi
    HOME="$PRIVATE_HOME" codesign --force --sign "$SIGN" --keychain "$RELEASE_KEYCHAIN" --options runtime --timestamp=none ${2:+--entitlements "$2"} "$1"
}
# With the hardened runtime, a program loads only libraries from Apple or from its own team.
# A self-signed certificate has no team, so llama-server needs an exception for its own libraries. Nothing else gets it:
# Proofly itself loads only libraries from Apple.
EXCEPTION=scripts/release.entitlements

# llama-server and only the libraries it loads.
for file in libllama-server-impl.dylib libllama-common.1.dylib libmtmd.1.dylib libllama.1.dylib \
    libggml.1.dylib libggml-base.1.dylib libggml-cpu.1.dylib libggml-blas.1.dylib libggml-metal.1.dylib libggml-rpc.1.dylib llama-server; do
    cp -L "$CACHE/$file" "$APP/Contents/Helpers/$file"
    if [ "$file" = llama-server ]; then sign "$APP/Contents/Helpers/$file" "$EXCEPTION"; else sign "$APP/Contents/Helpers/$file"; fi
done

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
</dict></plist>
P
sign "$APP"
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
echo "Built ${APP#"$ROOT/"} $VERSION ($BUILD)"
