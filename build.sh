#!/bin/sh
# Builds build/Proofly.app. Needs only the Xcode Command Line Tools.
# Set SIGN_IDENTITY to a code signing identity to keep the macOS permission across rebuilds.
set -e
cd "$(dirname "$0")"
swift build -c release --product Proofly
APP=build/Proofly.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$(swift build -c release --show-bin-path)/Proofly" "$APP/Contents/MacOS/Proofly"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.proofly.app</string>
<key>CFBundleName</key><string>Proofly</string>
<key>CFBundleExecutable</key><string>Proofly</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP"
