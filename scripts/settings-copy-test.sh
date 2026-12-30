#!/bin/sh
# Starts Proofly once with settings saved under an old ID, and checks that it copies them before it reads any.
# Works on a small copy of the app with made-up IDs. Never touches Proofly's own settings, and loads no model.
set -e
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
id=proofly-test-$$
app=$dir/Test.app
clean() {
    for domain in $id $id-old; do defaults delete $domain >/dev/null 2>&1 || true; rm -f ~/Library/Preferences/$domain.plist; done
    rm -rf "$dir"
}
trap clean EXIT
trap 'exit 1' INT TERM

mkdir -p "$dir/code" "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Frameworks"
cp -R Package.swift Sources "$dir/code/"
settings=$dir/code/Sources/ProoflyCore/OldSettings.swift
sed "s/\"local\.proofly\.app\"/\"$id-old\"/" Sources/ProoflyCore/OldSettings.swift > "$settings"
if ! grep -q "bundleID = \"$id-old\"" "$settings"; then echo "FAIL could not replace the old ID"; exit 1; fi
swift build --package-path "$dir/code" --product Proofly > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; exit 1; }
bin=$(swift build --package-path "$dir/code" --show-bin-path)
cp "$bin/Proofly" "$app/Contents/MacOS/"
cp -R "$bin/Sparkle.framework" "$app/Contents/Frameworks/"
plutil -create xml1 "$app/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string $id "$app/Contents/Info.plist"
plutil -insert CFBundleExecutable -string Proofly "$app/Contents/Info.plist"
plutil -insert LSUIElement -bool true "$app/Contents/Info.plist"
cp /usr/bin/true "$app/Contents/Helpers/llama-server"  # stands in for the engine, which Proofly looks for before the model
codesign --force --sign - "$app" 2>/dev/null

# There is no model at this path, so --check ends right away and names the path it was given.
defaults write $id-old modelPath "$dir/old.gguf"
defaults write $id-old enabled -bool false
open -g -n -W --stdout "$dir/output" "$app" --args --check "I has a apple"
if ! grep -q "Model file not found: $dir/old.gguf" "$dir/output"; then echo "FAIL the first launch does not use the old settings: $(cat "$dir/output")"; exit 1; fi
echo "ok   the first launch already uses the old settings"
if [ "$(defaults read $id enabled 2>/dev/null)" != 0 ]; then echo "FAIL the old settings are not saved under the new ID"; exit 1; fi
echo "ok   the old settings are saved under the new ID"
