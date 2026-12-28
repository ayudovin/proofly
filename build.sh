#!/bin/sh
# Builds build/Proofly.app with llama.cpp inside. Needs only the Xcode Command Line Tools.
# Set SIGN_IDENTITY to a code signing identity to keep the macOS permission across rebuilds.
set -e
cd "$(dirname "$0")"
[ "$(uname -m)" = arm64 ] || { echo "Proofly needs a Mac with Apple silicon." >&2; exit 1; }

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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$(swift build -c release --show-bin-path)/Proofly" "$APP/Contents/MacOS/Proofly"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$CACHE/LICENSE" "$APP/Contents/Resources/llama.cpp-LICENSE.txt"

# llama-server and only the libraries it loads.
SIGN="${SIGN_IDENTITY:--}"
for file in llama-server libllama-server-impl.dylib libllama-common.1.dylib libmtmd.1.dylib libllama.1.dylib \
    libggml.1.dylib libggml-base.1.dylib libggml-cpu.1.dylib libggml-blas.1.dylib libggml-metal.1.dylib libggml-rpc.1.dylib; do
    cp -L "$CACHE/$file" "$APP/Contents/Helpers/$file"
    codesign --force --sign "$SIGN" "$APP/Contents/Helpers/$file"
done

cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.proofly.app</string>
<key>CFBundleName</key><string>Proofly</string>
<key>CFBundleExecutable</key><string>Proofly</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign "$SIGN" "$APP"
"$APP/Contents/Helpers/llama-server" --version >/dev/null 2>&1 || { echo "The bundled llama-server does not start." >&2; exit 1; }
echo "Built $APP"
