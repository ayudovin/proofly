#!/bin/bash
# Updates a real copy of Proofly from version A to version B with Sparkle, and tries what must not work.
#
#   update-test.sh [model.gguf]     with a model, also updates while the model is loaded. The model is only read.
#
# Makes its own keys, server, settings and bundle ID, and installs only in its own temporary folder. No key is left behind.
# It cannot find, quit or replace another copy of Proofly, because Sparkle looks for the bundle ID and the path of the copy it runs in.
# Its windows take the focus. Set IDLE_SECONDS=120 to wait until nobody has used the Mac for that long, and to stop when someone does.
# Set WORK to a new folder to keep the two versions there, and PARTS to run only some of: place libraries consent focus refuse paused key model.
set -euo pipefail
cd "$(dirname "$0")/.."
model=${1-}
[ -z "$model" ] || [ -f "$model" ] || { echo "There is no model at $model." >&2; exit 1; }
PARTS=${PARTS:-place libraries consent focus refuse paused key model}
# Not in a folder for temporary files, where Proofly warns at each launch.
dir=$(mktemp -d ~/Library/Caches/proofly-update-test.XXXXXX)
temporary=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; wait; rm -rf "$dir" "$temporary"' EXIT  # until there is more to clean up
trap 'exit 1' INT TERM HUP
dir=$(cd "$dir" && pwd -P)
work=${WORK:-$dir/work}
fail() { echo "FAIL $1"; [ ! -f "$dir/app.log" ] || tail -15 "$dir/app.log"; exit 1; }
ok() { echo "ok   $1"; }
. scripts/patiently.sh
unsigned() { sed -e '/<!-- sparkle-signatures:/{' -e 's/<!-- .*//' -e q -e '}'; }  # a feed without the signature. It starts right after the last tag.

# --- The two versions, their keys and the feed

if [ ! -f "$work/id" ]; then
    mkdir -p "$work/repo/.build" "$work/www"
    id=proofly-update-test-$$
    port=$(/usr/bin/python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
    cp -R Package.swift Sources assets scripts build.sh update.env release-certificate.env .gitignore "$work/repo/"
    for archive in .build/llama-*.tar.gz; do [ ! -f "$archive" ] || cp "$archive" "$work/repo/.build/"; done
    git init -q --bare "$work/origin"
    git init -q "$work/repo"
    git -C "$work/repo" remote add origin "$work/origin"

    # The copy differs from Proofly only in its IDs, the model file to download, the setup window, which would take the focus, and the driver.
    head -c 40000000 /dev/urandom > "$work/www/model.bin"
    code=$work/repo/Sources
    change() {  # file, sed command, text that must be there afterwards
        sed -i '' -E "$2" "$1"
        grep -qF -- "$3" "$1" || fail "could not change $(basename "$1")"
    }
    change "$work/repo/build.sh" "s/io\.github\.ayudovin\.proofly/$id/" "<string>$id</string>"
    change "$work/repo/scripts/make-feed.sh" "s/io\.github\.ayudovin\.proofly/$id/g" "bundleIdentifier>$id<"
    change "$work/repo/scripts/check-app.sh" "s/io\.github\.ayudovin\.proofly/$id/g" "identifier \\\"$id"
    change "$work/repo/scripts/check-feed.swift" "s/io\.github\.ayudovin\.proofly/$id/g" "\"$id\""
    if grep -q 'io\.github\.ayudovin\.proofly' "$work/repo/build.sh" "$work/repo/scripts/make-feed.sh" "$work/repo/scripts/make-disk-image.sh" "$work/repo/scripts/check-app.sh" "$work/repo/scripts/check-feed.swift"; then fail "the real bundle ID is still there"; fi
    change "$code/ProoflyCore/OldSettings.swift" "s/\"local\.proofly\.app\"/\"$id-old\"/" "bundleID = \"$id-old\""
    change "$code/ProoflyCore/ModelDownload.swift" "s|https://huggingface[^\"]*|http://127.0.0.1:$port/model.bin|" "$port/model.bin"
    change "$code/ProoflyCore/ModelDownload.swift" "s/size: 2_740_937_888/size: 40_000_000/" "40_000_000"
    change "$code/ProoflyCore/ModelDownload.swift" "s/sha256: \"[0-9a-f]{64}\"/sha256: \"$(shasum -a 256 "$work/www/model.bin" | cut -d' ' -f1)\"/" "$(shasum -a 256 "$work/www/model.bin" | cut -d' ' -f1)"
    change "$code/Proofly/AppController.swift" "s/if !setup.isComplete \{ showSetup\(\) \}//" "updates?.start()"
    if grep -q "setup.isComplete { showSetup() }" "$code/Proofly/AppController.swift"; then fail "the setup window is still there"; fi
    change "$code/Proofly/main.swift" "s/^( *)withExtendedLifetime/\1TestDriver.start(controller)\n&/" "TestDriver.start"
    cp scripts/update-test/TestDriver.swift "$code/Proofly/"

    export NEW_CACHES=$dir/new-caches  # one for all calls of the scripts below
    password=$(openssl rand -hex 16)
    keys=$work/repo/scripts/release-keys.sh
    printf '%s\n' "$password" "$password" | "$keys" create-certificate "$work/keys" > /dev/null
    printf '%s\n' "$password" "$password" | "$keys" create-update-key "$work/update" > /dev/null
    printf '%s\n' "$password" | "$keys" restore "$work/keys/proofly-certificate.backup" "$work/release.keychain-db" > /dev/null
    export RELEASE_KEYCHAIN=$work/release.keychain-db KEEP_UNLOCKED=1  # for two builds. The file is deleted below.
    certificate=$(sed -n 's/^Certificate SHA-1: *//p' "$work/keys/public.txt")
    change "$work/repo/release-certificate.env" "s/^CERTIFICATE_SHA1=.*/CERTIFICATE_SHA1=$certificate/" "=$certificate"
    feed=http://127.0.0.1:$port/appcast.xml
    change "$work/repo/update.env" "s|^UPDATE_PUBLIC_KEY=.*|UPDATE_PUBLIC_KEY=$(sed -n 's/^Public update key: *//p' "$work/update/public.txt")|" "="
    for version in "0.91 91 A" "0.92 92 B"; do
        read -r number build name <<< "$version"
        printf 'VERSION=%s\nBUILD=%s\n' "$number" "$build" > "$work/repo/version.env"
        git -C "$work/repo" add -A
        git -C "$work/repo" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q -m "$number"
        "$work/repo/build.sh" --release --test-feed "$feed" > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; fail "building $name"; }
        mkdir "$work/$name"
        mv "$work/repo/build/release/Proofly.app" "$work/$name/"
    done
    "$work/repo/scripts/make-disk-image.sh" --test-feed "$feed" "$work/B/Proofly.app" "$work/www/Proofly.dmg" > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; fail "making the disk image"; }
    mkdir "$work/feed"
    ln "$work/www/Proofly.dmg" "$work/feed/"
    make_feed() { printf '%s\n' "$password" | "$work/repo/scripts/make-feed.sh" "$@" "http://127.0.0.1:$port" "$work/update/proofly-update-key.backup" > "$dir/build.log" 2>&1; }
    no_feed() {  # what is wrong, text of the message, arguments for make-feed.sh
        local what=$1 wanted=$2; shift 2
        if make_feed "$@"; then fail "a feed for $what"; fi
        grep -qF -- "$wanted" "$dir/build.log" || { cat "$dir/build.log"; fail "another message for $what"; }
        [ ! -e "${!#}/appcast.xml" ] || fail "a feed for $what was left"
    }
    # C changes the update key, and D is the release after it. Both are B with other settings, signed again. Made while the feeds are checked, to save time.
    printf '%s\n' "$password" "$password" | "$keys" create-update-key "$work/new-update" > /dev/null
    public_key() { sed -n 's/^Public update key: *//p' "$work/$1/public.txt"; }
    new_version() {  # name, version, build number, old public update key if this changes the key. Stops at the first failure.
        local copy=$work/repo-$1 app=$work/$1/Proofly.app result=$work/feed-$1
        mkdir "$work/$1" "$result"
        printf 'VERSION=%s\nBUILD=%s\n' "$2" "$3" > "$copy/version.env"
        sed -i '' "s|^UPDATE_PUBLIC_KEY=.*|UPDATE_PUBLIC_KEY=$(public_key new-update)|; s|^UPDATE_KEY_CHANGE_FROM=.*|UPDATE_KEY_CHANGE_FROM=$4|" "$copy/update.env"
        cp -R "$work/B/Proofly.app" "$app"
        plutil -replace CFBundleShortVersionString -string "$2" "$app/Contents/Info.plist"
        plutil -replace CFBundleVersion -string "$3" "$app/Contents/Info.plist"
        plutil -replace SUPublicEDKey -string "$(public_key new-update)" "$app/Contents/Info.plist"
        ( . scripts/private-keychain-home.sh; trap remove_private_home EXIT; make_private_home "$RELEASE_KEYCHAIN"
            HOME=$PRIVATE_HOME codesign --force --sign "$certificate" --preserve-metadata=entitlements,requirements,flags,runtime "$app" )
        "$copy/scripts/make-disk-image.sh" --test-feed "$feed" "$app" "$result/Proofly.dmg"
        new_feed() { printf '%s\n' "$password" | "$copy/scripts/make-feed.sh" --test-feed "$feed" ${2:+"$2"} "$result" "http://127.0.0.1:$port" "$work/$1/proofly-update-key.backup"; }
        if [ -z "$4" ]; then new_feed new-update; return; fi
        if new_feed new-update --change-update-key > "$dir/wrong-key.log" 2>&1; then echo "a change of the update key was signed with the new key"; exit 1; fi
        cat "$dir/wrong-key.log"
        grep -q "not the backup of the key that installed copies expect" "$dir/wrong-key.log" && [ ! -e "$result/appcast.xml" ] || { echo "another message for the wrong backup"; exit 1; }
        new_feed update --change-update-key
    }
    # Before that, because two downloads into the same empty cache disturb each other
    ( . scripts/new-caches.sh; use_new_caches "$NEW_CACHES"; swift package --scratch-path "$work/tools" resolve ) > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; fail "getting Sparkle's tools"; }
    compgen -G "$NEW_CACHES/Library/Caches/org.swift.swiftpm/artifacts/*" > /dev/null || fail "Sparkle's tools are not in the shared cache"
    for name in C D; do  # the checks of the feeds change the files in the first one
        mkdir "$work/repo-$name"
        cp -R "$work/repo/scripts" "$work/repo/Sources" "$work/repo/"Package.* "$work/repo/"*.env "$work/repo-$name/"
    done
    new_version C 0.93 93 "$(public_key update)" > "$dir/C.log" 2>&1 & jobs=$!
    new_version D 0.94 94 "" > "$dir/D.log" 2>&1 & jobs="$jobs $!"
    no_feed "a test build at the real address" "is a test build" "$work/feed"
    no_feed "a test build with another address" "is not a test build for" --test-feed https://example.com/appcast.xml "$work/feed"
    sed -i '' "s/=.*/=0123456789012345678901234567890123456789/" "$work/repo/release-certificate.env"
    no_feed "another certificate" "not signed as Proofly" --test-feed "$feed" "$work/feed"
    sed -i '' "s/=.*/=$certificate/" "$work/repo/release-certificate.env"
    mkdir "$dir/bad" "$dir/bad/app" "$dir/bad/feed"
    bad() { rm -f "$dir/bad/feed/"*; ditto -ck --keepParent "$dir/bad/app/Proofly.app" "$dir/bad/feed/Proofly.zip"; }
    cp -R "$work/B/Proofly.app" "$dir/bad/app/"
    codesign --force --sign - "$dir/bad/app/Proofly.app" 2>/dev/null; bad
    no_feed "an app without the certificate" "not signed as Proofly" --test-feed "$feed" "$dir/bad/feed"
    cp "$work/repo/update.env" "$dir/bad/update.env"
    sed -i '' "s|^UPDATE_PUBLIC_KEY=.*|UPDATE_PUBLIC_KEY=$(openssl rand -base64 32)|" "$work/repo/update.env"
    no_feed "another public update key" "another public update key" --test-feed "$feed" "$work/feed"
    cp "$dir/bad/update.env" "$work/repo/update.env"
    make_feed --test-feed "$feed" "$work/feed" || { cat "$dir/build.log"; fail "making the feed"; }
    ok "a feed is made only for an app with the right ID, certificate, update key and feed address"
    # The same feed for another app, correctly signed.
    sed "s/>$id</>$id-other</" "$work/feed/appcast.xml" | unsigned > "$work/feed/other.xml"
    printf '%s\n' "$password" | "$keys" update-key "$work/update/proofly-update-key.backup" |
        "$(ls -d "$work"/tools/artifacts/*/Sparkle/bin)/sign_update" --ed-key-file - "$work/feed/other.xml" > /dev/null
    for job in $jobs; do wait "$job" || { cat "$dir/C.log" "$dir/D.log"; fail "making the versions with a new update key"; }; done
    ok "the release that changes the update key needs the backup of the old one"
    rm -rf "$work/new-update" "$work/C" "$work/D" "$work/repo-C" "$work/repo-D"
    rm -rf "$work/tools" "$work/keys" "$work/update" "$work/release.keychain-db"  # nothing needs them any more
    echo "$id $port" > "$work/id"
    ok "built versions A and B, signed with throwaway keys"
fi
read -r id port < "$work/id"
oldest=$(defaults read "$work/B/Proofly.app/Contents/Info" LSMinimumSystemVersion)
[ "$oldest" = 15.0 ] && grep -q "<sparkle:minimumSystemVersion>$oldest</sparkle:minimumSystemVersion>" "$work/feed/appcast.xml" ||
    fail "the feed does not give the app's oldest macOS, $oldest"

# --- Running a copy

app=$dir/Applications/Proofly.app
temporary=$(cd "$temporary" && pwd -P)
# macOS shows the same folder as /var/... or /private/var/..., depending on who started the program.
mine() { pgrep -f "^(/private)?(${dir#/private}|${temporary#/private})/.*Proofly.app/$1" || true; }
others() { ps -axo pid=,comm= | grep '/Contents/MacOS/Proofly$' | grep -vF -e "${dir#/private}" -e "${temporary#/private}" || true; }
disks=()
close_disks() {
    local disk
    for disk in ${disks[@]+"${disks[@]}"}; do hdiutil detach -quiet "$disk" || hdiutil detach -quiet -force "$disk" || return 1; done
    disks=()
}
idle() { echo $(($(ioreg -c IOHIDSystem -d 4 -r | sed -n 's/.*"HIDIdleTime" = \([0-9]*\)$/\1/p' | head -1) / 1000000000)); }
forget() {  # settings and caches of the test ID only
    defaults delete "$1" > /dev/null 2>&1 || true
    rm -rf ~/Library/Preferences/"$1".plist ~/Library/Caches/"$1" ~/Library/HTTPStorages/"$1" ~/Library/HTTPStorages/"$1".binarycookies ~/Library/WebKit/"$1" ~/Library/"Saved Application State/$1.savedState"
}
clean() {
    # The server and every loop that watches something
    # shellcheck disable=SC2046
    kill $(jobs -p) 2>/dev/null || true
    stop_app
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" > /dev/null 2>&1 || true
    forget "$id"; forget "$id-old"
    close_disks || { echo "FAIL a disk image is still open: ${disks[*]}"; exit 1; }
    rm -rf "$dir" "$temporary"
}
stop_app() {
    local pids; pids="$(mine '') $(pgrep -f "Caches/$id/" || true)"
    # shellcheck disable=SC2086
    [ -z "${pids// /}" ] || kill $pids 2>/dev/null || true
    for _ in $(seq 50); do [ -n "$(mine '')" ] || return 0; sleep 0.1; done
    kill -9 $(mine '') 2>/dev/null || true
}
trap clean EXIT
trap 'exit 1' INT TERM HUP
mkdir "$dir/www" "$dir/Applications"
cp "$work"/www/* "$dir/www/"
touch "$dir/requests"
/usr/bin/python3 -I scripts/update-test/server.py "$dir/www" "$dir/requests" "$port" &
others_before=$(others)

if [ -n "${IDLE_SECONDS-}" ]; then
    until [ "$(idle)" -ge "$IDLE_SECONDS" ]; do sleep 5; done
    (while [ "$(idle)" -ge 3 ]; do sleep 0.5; done; echo "FAIL stopped, because someone uses the Mac"; kill -TERM $$) &
fi

until_true() {  # seconds, command
    local end=$((SECONDS + $1)); shift
    until "$@"; do [ $SECONDS -lt $end ] || return 1; sleep 0.2; done
}
number=0
tell() {  # command for the copy. Sets answer.
    number=$((number + 1))
    printf '%s %s\n' "$number" "$1" > "$dir/command.new"
    mv "$dir/command.new" "$dir/command"
    until_true "${2:-10}" grep -q " reply $number " "$dir/app.log" || fail "no answer to: $1"
    answer=$(sed -n "s/^.* reply $number //p" "$dir/app.log")
    case "$answer" in FAIL*) return 1 ;; esac
}
shows() { tell windows; case "$answer" in *"$1"*) ;; *) return 1 ;; esac; }
offers() { tell menu; case "$answer" in *"$1"*) ;; *) return 1 ;; esac; }
press() { until_true "${2:-20}" tell "press $1" || { tell windows; fail "no button $1 in: $answer"; }; }
requests() { grep -c "$1" "$dir/requests" || true; }  # appcast.xml or Proofly.dmg
focus() { grep -c took-focus "$dir/app.log" || true; }
focused() { [ "$(focus)" -gt 0 ]; }
starts() { grep -c " $1 start " "$dir/app.log" || true; }
started() { [ "$(starts "$1")" -gt "$2" ]; }
offer() { cp "$work/feed-$1/appcast.xml" "$work/feed-$1/Proofly.dmg" "$dir/www/"; }  # C or D
set_feed() { cp "$work/feed/${1:-appcast.xml}" "$dir/www/appcast.xml"; cp "$work/www/Proofly.dmg" "$dir/www/"; }
fresh() {  # a new copy of A, with new settings
    stop_app
    rm -rf "$app" "$dir/models" "$dir/requests" "$dir/app.log"
    forget "$id"
    touch "$dir/requests" "$dir/app.log"
    cp -R "$work/A/Proofly.app" "$app"
    defaults write "$id" testFolder "$dir"
    defaults write "$id" modelFolder "$dir/models"
    set_feed
}
launch() {
    # Sparkle quits and replaces the app at this path with this ID. Both must be ours.
    [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" = "$id" ] || fail "the copy has another bundle ID"
    local before; before=$(starts "${1:-0.91}")
    # shellcheck disable=SC2086
    open -n -g "$app" ${arguments:+--args $arguments}
    until_true 15 started "${1:-0.91}" "$before" || fail "the copy did not start"
    sed -n 's/.* start pid=\([0-9]*\) .*/\1/p' "$dir/app.log" | tail -1 >> "$dir/pids"
}
arguments=
version() { defaults read "$app/Contents/Info" CFBundleShortVersionString; }
quit() { tell quit; until_true 10 gone || fail "the copy did not quit"; }
gone() { [ -z "$(mine '')" ]; }
installed() {  # version B, or the given one, after pressing Install Update
    local new=${1:-0.92} before; before=$(starts "$new")
    press "Install Update"
    press "Install and Relaunch" 40
    until_true 40 started "$new" "$before" || fail "version $new did not start"
    [ "$(version)" = "$new" ] || fail "version $new is not installed"
    codesign --verify --deep --strict "$app" || fail "the installed update has no valid signature"
}
still_works() { tell menu; [ "$(version)" = 0.91 ] && codesign --verify --deep --strict "$app" || fail "version A changed after $1"; }
connections() {  # port and network interface of every connection that the copies made since $began, from the log of macOS
    sleep 2  # until the log has them
    /usr/bin/log show --style compact --start "$began" --predicate 'process == "Proofly" AND subsystem == "com.apple.network" AND eventMessage CONTAINS "event: path:satisfied"' |
        grep -F "$(sed 's/.*/Proofly[&:/' "$dir/pids")" | sed -E 's/.*\[C[0-9.]+ [^ ]*(:[0-9]+) .*interface: ([a-z0-9]+).*/\1 \2/' || true
}
plain_requests() {  # nothing but the address, the version and what every request has
    /usr/bin/python3 -I - "$dir/requests" <<'P' || fail "a request says more than it should"
import json, sys
allowed = {"Host", "User-Agent", "Accept", "Accept-Language", "Accept-Encoding", "Connection", "Cache-Control", "Pragma", "Priority"}
names = set()
for line in open(sys.argv[1]):
    request = json.loads(line)
    if "?" in request["request"] or set(request["headers"]) - allowed or request["headers"]["User-Agent"] != "Proofly/0.91 Sparkle/2.11.1":
        sys.exit(line)
    names |= set(request["headers"])
print("     sent:", request["request"], request["headers"])
print("     headers in all requests:", ", ".join(sorted(names)))
P
}
part() { case " $PARTS " in *" $1 "*) ;; *) return 1 ;; esac; }

# --- The place it runs in

if part place; then
    fresh
    defaults write "$id" checkForUpdates -bool false  # or Sparkle asks at the second launch
    launch; sleep 1; tell windows
    [ "$answer" = "" ] || fail "a window at launch in a normal folder: $answer"
    quit
    ok "no warning in a normal folder"
    installed_app=$app
    [ -z "$model" ] || defaults write "$id" modelPath "$model"
    # macOS makes the third place only for a downloaded app that Apple checked or the user approved, so this one only has the same kind of path.
    mkdir -p "$dir/Disk" "$temporary/AppTranslocation/0/d"
    for place in "$dir/Disk" "$temporary/AppTranslocation/0/d" "$temporary"; do
        if [ "$place" = "$temporary" ]; then cp -R "$work/B/Proofly.app" "$place/"
        else patiently hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$place" "$work/www/Proofly.dmg"; disks+=("$place"); fi
        app=$place/Proofly.app
        launch 0.92
        until_true 10 shows "Move Proofly to Applications" || fail "no warning in $place: $answer"
        press "Quit Proofly"; until_true 10 gone || fail "Quit Proofly does not quit"
        launch 0.92
        press "Continue Anyway"; sleep 1; tell windows
        [ "$answer" = "" ] || fail "the warning stays open: $answer"
        offers "Check Text" || fail "Proofly does not go on after the warning: $answer"
        if [ -n "$model" ]; then  # the check of the app's signature must pass here too
            tell "correct I has a apple." 90
            case "$answer" in "answer: I have an apple."*) ;; *) fail "Proofly does not correct a sentence in $place: $answer" ;; esac
        fi
        quit
        close_disks || fail "the disk image cannot be closed"
        ok "warns in $place, and goes on if the user wants"
    done
    app=$installed_app
fi

# --- Libraries

failed=
if part libraries; then
    fresh
    defaults write "$id" modelPath "$dir/none.gguf"
    helper=$app/Contents/Helpers/llama-server
    open -g -n -W --stdout "$dir/output" "$app" --args --check "I has a apple"
    grep -q "Model file not found" "$dir/output" || fail "Proofly does not start with its libraries"
    "$helper" --version > /dev/null 2>&1 || fail "llama-server does not start with its libraries"
    # The same libraries with another signature. Neither program gets as far as running its own code.
    codesign --force --sign - "$app/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle" "$app/Contents/Helpers/libggml.1.dylib" 2>/dev/null
    # Fails at the end, so that one run shows the result for both programs and all other parts.
    for program in "$app/Contents/MacOS/Proofly" "$helper"; do
        name=$(basename "$program")
        if (ulimit -c 0; "$program" --version) > "$dir/output" 2>&1; then
            echo "FAIL $name starts with other libraries"; failed="$failed $name"
        elif ! grep -q "not valid for use in process" "$dir/output"; then
            echo "FAIL $name stops for another reason"; cat "$dir/output"; failed="$failed $name"
        else
            ok "$name loads only the libraries that were signed with it"
        fi
    done
fi

# --- Consent

if part consent; then
    fresh
    began=$(date '+%Y-%m-%d %H:%M:%S')
    launch; sleep 6
    offers "[ ] Check for Updates Automatically" || fail "the switch is not off at first: $answer"
    [ "$(cat "$dir/requests")" = "" ] || fail "a request at the first launch"
    quit; launch
    until_true 10 shows "Check for updates automatically?" || fail "Sparkle does not ask at the second launch: $answer"
    case "$answer" in *profile*|*"Automatically download"*) fail "Sparkle offers more than checking: $answer" ;; esac
    sleep 6
    [ "$(cat "$dir/requests")" = "" ] || fail "a request before the answer"
    ok "no request before consent, at the first and the second launch"
    press "Don’t Check"; sleep 6
    quit; launch; sleep 6
    if shows "Check for updates automatically?"; then fail "Sparkle asks again"; fi
    # Sparkle's own settings are not an answer, also while the copy runs
    defaults write "$id" SUEnableAutomaticChecks -bool true; sleep 4
    [ "$(cat "$dir/requests")" = "" ] || fail "Sparkle's setting replaces the no"
    offers "[ ] Check for Updates Automatically" || fail "the switch is on after no"
    [ "$(cat "$dir/requests")" = "" ] || fail "a request after no"
    [ -z "$(connections)" ] || fail "a connection without consent: $(connections)"
    ok "after no, no request by itself, also after a restart, and no other connection"
    tell "choose Check for Updates…"
    until_true 10 shows "Install Update" || fail "a check by hand finds nothing: $answer"
    [ "$(requests appcast.xml)" = 1 ] && [ "$(requests Proofly.dmg)" = 0 ] || fail "wrong requests: $(cat "$dir/requests")"
    # Without automatic checks, Sparkle has no Remind Me Later here.
    tell close; sleep 3
    if shows "Install Update"; then fail "the window about the update stays open"; fi
    [ "$(requests .)" = 1 ] || fail "more requests after a check by hand"
    ok "a check by hand asks once and downloads nothing before the user agrees"
    tell "choose Check for Updates Automatically"
    offers "[x] Check for Updates Automatically" || fail "the switch does not turn on: $answer"
    quit; defaults delete "$id" SULastCheckTime; launch  # the last check was just now, and the next one is due a day later
    until_true 10 offers "Update Available" || fail "no check after switching it on: $answer"
    [ "$(requests appcast.xml)" = 2 ] || fail "switching it on made $(requests appcast.xml) requests in total"
    quit; plain_requests
    ok "the switch in the menu allows checks"
    fresh
    for setting in "SUEnableAutomaticChecks -bool true" "SUSendProfileInfo -bool true" "SUHasLaunchedBefore -bool true" "SUFeedURL http://127.0.0.1:$port/other.xml"; do
        # shellcheck disable=SC2086
        defaults write "$id" $setting
    done
    arguments="-SUEnableAutomaticChecks YES -checkForUpdates YES -SUSendProfileInfo YES -SUFeedURL http://127.0.0.1:$port/other.xml"
    launch; sleep 5
    offers "[ ] Check for Updates Automatically" || fail "a launch argument switches automatic checks on: $answer"
    [ "$(cat "$dir/requests")" = "" ] || fail "settings or launch arguments start a check: $(cat "$dir/requests")"
    quit; arguments=
    # Sparkle counts the check that was not allowed, and the next one would be due a day later.
    defaults delete "$id" SULastCheckTime || fail "Sparkle did not try to check, so this shows nothing"
    launch; sleep 3
    [ "$(cat "$dir/requests")" = "" ] || fail "settings start a check: $(cat "$dir/requests")"
    ok "settings and launch arguments for Sparkle do not replace the question"
    press "Check Automatically"
    until_true 10 offers "Update Available" || fail "no check after yes: $answer"
    [ "$(requests appcast.xml)" = 1 ] && [ "$(requests Proofly.dmg)" = 0 ] || fail "wrong requests after yes: $(cat "$dir/requests")"
    quit; plain_requests
    # The three requests, and nothing else. This also shows that the test sees connections.
    [ "$(connections)" = "$(printf ":$port lo0\n:$port lo0\n:$port lo0")" ] || fail "other connections than three to the update server: $(connections)"
    ok "after yes it checks once, only at the update server and without a system profile"
fi

# --- Focus

if part focus; then
    # No app can take the focus then, so the test would pass without a reason.
    if ioreg -n Root -d 1 -a | grep -A1 CGSSessionScreenIsLocked | grep -q '<true/>'; then fail "the screen is locked, so the focus cannot be tested"; fi
    fresh
    defaults write "$id" checkForUpdates -bool true
    launch  # never checked before, so it checks right away, which is when Sparkle would take the focus
    until_true 15 offers "Update Available: Proofly 0.92…" || fail "no menu item for the update: $answer"
    sleep 1; tell windows
    [ "$answer" = "" ] && [ "$(focus)" = 0 ] || fail "an update at launch opened a window or took the focus: $answer"
    quit
    # Due a few seconds after the launch
    defaults write "$id" SULastCheckTime -date "$(date -u -v-86392S '+%Y-%m-%d %H:%M:%S +0000')"
    launch
    if offers "Update Available"; then fail "the check came too early"; fi
    until_true 40 offers "Update Available: Proofly 0.92…" || fail "no check by the timer: $answer"
    sleep 1; tell windows
    [ "$answer" = "" ] && [ "$(focus)" = 0 ] || fail "an update by the timer opened a window or took the focus: $answer"
    [ "$(requests Proofly.dmg)" = 0 ] || fail "the update was downloaded without asking"
    ok "an available update shows only a menu item: no window, no focus, no download"
    tell "choose Update Available"
    until_true 10 shows "Install Update" || fail "the menu item does not show the update: $answer"
    until_true 5 focused || fail "the test does not notice when the copy takes the focus"
    seen() { ! offers "Update Available"; }
    until_true 5 seen || fail "the menu item stays after the user saw the update"
    press "Remind Me Later"; quit
    ok "the menu item shows the update"
fi

# --- Changed files

refused() {  # what changed, text of the error
    until_true 30 shows "$2" || fail "no error about $1: $answer"
    press "Cancel Update"; sleep 1
    still_works "$1"
    [ "$(starts 0.92)" = 0 ] || fail "version B started after $1"
    ok "$1 is refused, and version A keeps working"
}
if part refuse; then
    fresh; launch
    printf 'X' | dd of="$dir/www/Proofly.dmg" bs=1 seek=1000000 conv=notrunc 2>/dev/null
    if cmp -s "$dir/www/Proofly.dmg" "$work/www/Proofly.dmg"; then fail "the update file is not changed"; fi
    tell "choose Check for Updates…"; press "Install Update"
    refused "a changed update file" "improperly signed"
    set_feed; sed -i '' 's|<title>0.92</title>|<title>0.93</title>|' "$dir/www/appcast.xml"
    if cmp -s "$dir/www/appcast.xml" "$work/feed/appcast.xml"; then fail "the feed is not changed"; fi
    tell "choose Check for Updates…"
    refused "a changed feed" "feed is improperly signed"
    # Sparkle would accept it after 20 days of failures
    defaults read "$id" SUInitialFailedFeedSigningValidationDate > /dev/null 2>&1 && fail "Sparkle remembers the failure, so it may accept the feed later"
    defaults write "$id" SUInitialFailedFeedSigningValidationDate -date "$(date -u -v-60d '+%Y-%m-%d %H:%M:%S +0000')"
    quit; defaults write "$id" checkForUpdates -bool false; launch
    tell "choose Check for Updates…"
    refused "a changed feed after 60 days of failures" "feed is improperly signed"
    unsigned < "$work/feed/appcast.xml" > "$dir/www/appcast.xml"
    tell "choose Check for Updates…"
    refused "a feed without a signature" "feed is improperly signed"
    set_feed other.xml
    tell "choose Check for Updates…"
    refused "a correctly signed feed of another app" "error occurred while parsing the update feed"
    # By itself, it stays silent
    set_feed; sed -i '' 's|<title>0.92</title>|<title>0.93</title>|' "$dir/www/appcast.xml"
    quit; defaults write "$id" checkForUpdates -bool true; defaults delete "$id" SULastCheckTime
    seen=$(requests appcast.xml); taken=$(focus)
    launch; checked() { [ "$(requests appcast.xml)" -gt "$seen" ]; }
    until_true 10 checked || fail "no automatic check"
    sleep 2; tell windows
    [ "$answer" = "" ] && [ "$(focus)" = "$taken" ] || fail "an automatic check of a changed feed opened a window or took the focus: $answer"
    if offers "Update Available"; then fail "a changed feed offers an update"; fi
    ok "an automatic check of a changed feed is silent"
    set_feed; tell "choose Check for Updates…"
    until_true 10 shows "Install Update" || fail "the right feed no longer works: $answer"
    tell close; quit; plain_requests
fi

# --- A paused download

if part paused; then
    fresh; launch
    part_file="$dir/models/Qwen3.5-4B-Q4_K_M.gguf.part"
    size() { stat -f %z "$part_file" 2>/dev/null || echo 0; }
    some() { [ "$(size)" -gt 5000000 ]; }
    tell download; until_true 20 some || fail "the download does not start"
    tell pause; paused() { tell model; [ "$answer" = missing ]; }
    until_true 5 paused || fail "the download does not pause: $answer"
    before=$(size); [ "$before" -lt 40000000 ] || fail "the download was too fast to pause"
    sum=$(shasum "$part_file")
    tell "choose Check for Updates…"; installed
    [ "$sum" = "$(shasum "$part_file")" ] || fail "the update changed the paused download"
    offers "Finish Setup" || fail "version B does not offer to finish the setup: $answer"
    tell download; ready() { tell model; [ "$answer" = ready ]; }
    until_true 40 ready || fail "the download does not finish: $answer"
    grep model.bin "$dir/requests" | tail -1 | grep -q "\"bytes=$before-\"" || fail "the download started over"
    cmp "$work/www/model.bin" "${part_file%.part}" || fail "the downloaded file is wrong"
    ok "a paused download continues after the update, from byte $before of 40000000"
    quit
fi

# --- A new update key

if part key; then
    fresh
    defaults write "$id" checkForUpdates -bool false  # or Sparkle asks at the second launch
    launch
    offer D; tell "choose Check for Updates…"
    refused "a feed with the new update key, when the release that changes the key was skipped," "feed is improperly signed"
    offer C; tell "choose Check for Updates…"; installed 0.93
    ok "an older copy accepts the release that changes the update key"
    offer D; tell "choose Check for Updates…"; installed 0.94
    ok "and then the next one, which is signed with the new key"
    quit
fi

# --- A loaded model

if part model && [ -z "$model" ]; then echo "SKIP the update with a loaded model: no model given"
elif part model; then
    fresh
    defaults write "$id" modelPath "$model"
    launch
    tell "correct I has a apple." 90; echo "     version A: $answer"
    old=$(mine Contents/Helpers/llama-server); [ -n "$old" ] || fail "no model server"
    [ "$(echo "$old" | wc -l)" -eq 1 ] || fail "more than one model server"
    # When the app and its server end, to a tenth of a second
    app_pid=$(mine Contents/MacOS/Proofly)
    (while kill -0 "$app_pid" 2>/dev/null; do sleep 0.05; done; n=0; while kill -0 $old 2>/dev/null; do n=$((n + 1)); sleep 0.05; done; echo "$n" > "$dir/leftover") &
    tell "choose Check for Updates…"; installed
    if kill -0 $old 2>/dev/null; then fail "the old model server still runs"; fi
    grep -q " 0.92 start .* old-servers=\[\]" "$dir/app.log" || fail "version B started before the old model server was gone: $(grep ' 0.92 start' "$dir/app.log")"
    until_true 5 test -f "$dir/leftover"
    [ "$(cat "$dir/leftover")" -le 1 ] || fail "the model server outlived version A by $(cat "$dir/leftover") x 0.05 s"
    ok "the model server is gone before version B starts"
    tell "correct I has a apple." 90; echo "     version B: $answer"
    case "$answer" in "answer: I have an apple."*) ;; *) fail "version B does not correct a sentence" ;; esac
    [ "$(mine Contents/Helpers/llama-server | wc -l)" -eq 1 ] || fail "not exactly one model server after the update"
    # A stopped program does not react to the signal that asks it to end.
    kill -STOP $(mine Contents/Helpers/llama-server)
    quit
    ok "version B loads the model, and no model server is left after quitting, even if it does not react"
fi

[ "$others_before" = "$(others)" ] || fail "another copy of Proofly was stopped or started: before: $others_before, now: $(others)"
ok "other running copies of Proofly are untouched"
[ -z "$failed" ] || { echo "FAIL the libraries of:$failed"; exit 1; }
