#!/bin/bash
# Tries release.sh with throwaway keys: the dry run, a release in a terminal of its own, what must stop it, and the upload to a local stand-in for GitHub.
# Never uses the real gh, and creates nothing on GitHub.
#
# The dry run uses release.sh as it is. For the rest, a copy finds some programs in another folder first: a list of running programs without bots,
# a compiler that builds only once, and git and gh that reach a repository in the temporary folder. release.sh itself has no such switch.
#
#   release-test.sh [part]...    checks dry-run release interrupt key files continue upload. All of them without arguments. They run at the same time.
set -euo pipefail
export LC_ALL=C  # the order of files depends on the language otherwise
cd "$(dirname "$0")/.."
if [ -z "${SHARED-}" ]; then
    SHARED=$(cd "$(mktemp -d)" && pwd -P)  # what was built once
    export SHARED NEW_CACHES="$SHARED/new-caches"
    trap 'kill $(jobs -p) 2>/dev/null || true; wait; rm -rf "$SHARED"' EXIT
    trap 'exit 1' INT TERM
    [ $# -gt 0 ] || set -- checks dry-run release interrupt key files continue upload
    # Fills the shared caches once, so that the parts do not all do it at the same time
    . scripts/new-caches.sh
    use_new_caches "$SHARED/new-caches"
    openssl rand -base64 32 | /usr/bin/swift scripts/public-update-key.swift > /dev/null
    for part in "$@"; do ( "$0" "$part" 2>&1 | while IFS= read -r line; do printf '%-9s %4s s  %s\n' "$part" "$SECONDS" "$line"; done ) & done
    failed= number=1
    for job in $(jobs -p); do
        wait "$job" || failed+=" ${!number}"
        number=$((number + 1))
    done
    [ -z "$failed" ] || { echo "FAIL in:$failed"; exit 1; }
    exit
fi
part=$1
case "$part" in checks|dry-run|release|interrupt|key|files|continue|upload) ;; *) echo "There is no part $part."; exit 1 ;; esac
dir=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' INT TERM
fail() { echo "FAIL $1"; [ ! -f "$dir/log" ] || tail -40 "$dir/log"; exit 1; }
ok() { echo "ok   $1"; }
keychain_settings() { security default-keychain; security login-keychain; security list-keychains; } 2>&1
before=$(keychain_settings || true)
mkdir "$dir/tmp" "$dir/tools" "$dir/github"
export TMPDIR=$dir/tmp  # shows what the command leaves behind
repo=$dir/proofly files=$dir/proofly-files github=$dir/github
password="a; \$b \`c\` \"d\\ #$(openssl rand -hex 12)"
update_password="e $(openssl rand -hex 12)"

# --- A repository with throwaway keys, and the stand-ins

mkdir "$repo"
cp -R Package.swift README.md Sources assets scripts build.sh release-certificate.env update.env .gitignore "$repo/"
"$repo/scripts/release-keys.sh" create-certificate "$dir/certificate" > /dev/null < <(printf '%s\n' "$password" "$password")
"$repo/scripts/release-keys.sh" create-certificate "$dir/other" > /dev/null < <(printf '%s\n' "$password" "$password")
"$repo/scripts/release-keys.sh" create-update-key "$dir/update" > /dev/null < <(printf '%s\n' "$update_password" "$update_password")
certificate=$dir/certificate/proofly-certificate.backup update=$dir/update/proofly-update-key.backup
sed -i '' "s|^CERTIFICATE_SHA1=.*|CERTIFICATE_SHA1=$(sed -n 's/^Certificate SHA-1: *//p' "$dir/certificate/public.txt")|" "$repo/release-certificate.env"
sed -i '' "s|^UPDATE_PUBLIC_KEY=.*|UPDATE_PUBLIC_KEY=$(sed -n 's/^Public update key: *//p' "$dir/update/public.txt")|" "$repo/update.env"
use_fingerprint() { sed -i '' "s|certificate leaf = H\"[^\"]*\"|certificate leaf = $1|" "$repo/README.md"; }
use_fingerprint "H\"$(sed -n 's/^Certificate SHA-1: *//p' "$dir/certificate/public.txt")\""
printf 'VERSION=0.4\nBUILD=4\n' > "$repo/version.env"

cp scripts/release-test/gh "$dir/tools/"
printf '#!/bin/sh\ncase "$*" in *comm=*) file=paths ;; *E*) file=variables ;; *) file=arguments ;; esac\ncat "%s/$file"\n' "$dir/processes" > "$dir/tools/ps"
printf '#!/bin/sh\ncat "%s/folders"\n' "$dir/processes" > "$dir/tools/lsof"
# Builds once, then gives the same files again
cat > "$dir/tools/swift" <<S
#!/bin/sh
[ "\$1" != package ] || echo "Getting Sparkle's tools"
# Filling new caches takes a while, so these calls share them. The dry run and release-signing-test.sh use the real ones.
[ "\$1" = build ] || export CLANG_MODULE_CACHE_PATH="$SHARED/new-caches/modules"
[ "\$1" = build ] || exec /usr/bin/swift "\$@"
until mkdir "$SHARED/lock" 2> /dev/null; do sleep 0.2; done
trap 'rmdir "$SHARED/lock"' EXIT
if [ ! -d "$SHARED/cache/bin" ]; then
    rm -rf "$SHARED/cache"; mkdir "$SHARED/cache"
    /usr/bin/swift build -c release --product Proofly && cp -R .build/artifacts "$SHARED/cache/" && cp -R "\$(/usr/bin/swift build -c release --show-bin-path)" "$SHARED/cache/unfinished" && mv "$SHARED/cache/unfinished" "$SHARED/cache/bin" || exit 1
fi
[ -d .build/artifacts ] || cp -R "$SHARED/cache/artifacts" .build/
[ "\$4" != --show-bin-path ] || echo "$SHARED/cache/bin"
S
cat > "$dir/tools/curl" <<S
#!/bin/sh
wanted=; for value; do [ "\$last" != -o ] || wanted=\$value; last=\$value; done
for file in "$PWD"/.build/llama-*.tar.gz "$SHARED"/llama; do [ ! -f "\$file" ] || { cp "\$file" "\$wanted"; exit; }; done
/usr/bin/curl "\$@" && cp "\$wanted" "$SHARED/llama.\$\$" && mv "$SHARED/llama.\$\$" "$SHARED/llama"
S
# Slow, so that there is time to interrupt it
printf '#!/bin/sh\n[ ! -e "%s/slow" ] || case "$*" in *--sign*) sleep 1 ;; esac\nexec /usr/bin/codesign "$@"\n' "$dir" > "$dir/tools/codesign"
chmod +x "$dir/tools/"*
printf '[url "%s"]\n\tinsteadOf = https://github.com/ayudovin/proofly\n' "$dir/origin" > "$dir/gitconfig"

git init -q --bare "$dir/origin"
git init -q "$repo"
git -C "$repo" config maintenance.auto false  # it would still write in the background when the folder is removed
git -C "$repo" remote add origin https://github.com/ayudovin/proofly
commit() { git -C "$repo" add -A; git -C "$repo" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m "$1"; }
commit "as it is"
git clone -q "$repo" "$dir/plain"
git -C "$dir/plain" remote set-url origin https://github.com/ayudovin/proofly
sed -i '' "s|env -i PATH=|env -i PATH=$dir/tools:|; s|GIT_CONFIG_GLOBAL=/dev/null|GIT_CONFIG_GLOBAL=$dir/gitconfig|" "$repo/scripts/release.sh"
sed -i '' "s|env -i PATH=|env -i PATH=$dir/tools:|; s|GIT_CONFIG_GLOBAL=/dev/null|GIT_CONFIG_GLOBAL=$dir/gitconfig|" "$repo/build.sh"
grep -q "PATH=$dir/tools:.*" "$repo/scripts/release.sh" && grep -q "GIT_CONFIG_GLOBAL=$dir/gitconfig" "$repo/scripts/release.sh" && grep -q "PATH=$dir/tools:" "$repo/build.sh" && grep -q "GIT_CONFIG_GLOBAL=$dir/gitconfig" "$repo/build.sh" || fail "could not change the copy"
sed -i '' "s|/usr/bin/swift|$dir/tools/swift|" "$repo/scripts/release-keys.sh"
grep -q "$dir/tools/swift" "$repo/scripts/release-keys.sh" || fail "could not change the copy"
commit "with stand-ins"
head=$(git -C "$repo" rev-parse HEAD)

reset_github() {  # as before the release
    rm -rf "$github" "$dir/origin"
    mkdir "$github"
    git init -q --bare "$dir/origin"
    git -C "$repo" push -q "$dir/origin" "$head:refs/heads/main"
    echo "$head" > "$github/main"
    echo "{\"workflow_runs\":[{\"head_sha\":\"$head\",\"status\":\"completed\",\"conclusion\":\"success\"}]}" > "$github/ci.json"
    echo '{"enabled":true}' > "$github/immutable.json"
    echo '[]' > "$github/releases.json"
}
clean_mac() {  # the owner's own Proofly was started by a bot, and does not count
    mkdir -p "$dir/processes"
    app="/Users/x/Library/Application Support/Claude/scratch/build/Proofly.app/Contents"
    printf '%s\n' "  1 0 /sbin/launchd" " 50 1 $app/MacOS/Proofly" " 51 50 /bin/sh" " 52 51 $app/Helpers/llama-server" " 60 1 /System/Library/CoreServices/CursorUIViewService" " 70 1 -zsh" > "$dir/processes/paths"
    printf '%s\n' " 51 /bin/sh -c parent=\$1 proofly 50 $app/Helpers/llama-server" " 70 -zsh" > "$dir/processes/arguments"
    printf '%s\n' " 50 $app/MacOS/Proofly CLAUDECODE=1" " 52 $app/Helpers/llama-server -m x CLAUDECODE=1" > "$dir/processes/variables"
    printf 'p70\nfcwd\nn/Users/x\n' > "$dir/processes/folders"
}
reset_github
clean_mac

in_terminal() { local status=0; PATH=$dir/tools:$PATH scripts/release-test/terminal.exp "$@" > "$dir/log" 2>&1 || status=$?; return $status; }
shows() { grep -qF -- "$1" "$dir/log" || fail "$2: it does not show \"$1\""; }
nothing_left() {  # of the keychain and the other temporary files, when the command has ended. A killed one or a closed window gets some seconds.
    for _ in $(seq "${patience:-1}"); do [ -n "$(ls "$dir/tmp" | grep '^proofly' || true)" ] || return 0; sleep 1; done
    fail "$1 left $(find "$dir/tmp" -maxdepth 3)"
}
unchanged_github() { [ ! -e "$github/changes" ] && [ "$(cat "$github/releases.json")" = "[]" ] && [ -z "$(git -C "$dir/origin" tag)" ] || fail "$1 changed something on GitHub"; }
stops() {  # text, name, arguments of release.sh, -- and what to type
    local wanted=$1 name=$2; shift 2
    if in_terminal "$repo/scripts/release.sh" "$@"; then fail "$name: it went on"; fi
    shows "$wanted" "$name"
    nothing_left "$name"
    ok "$name"
}
release=("$certificate" "$update")

make_release() {  # for the parts that need finished files. Keeps a copy.
    in_terminal "$repo/scripts/release.sh" "${release[@]}" -- "$ask" "$password" "$ask_update" "$update_password" "$confirm" "no" || fail "a release"
    cp -R "$files" "$dir/good"
    sum=$(shasum -a 256 "$files/Proofly.dmg" | cut -d' ' -f1)
}
ask="Password of the certificate backup" ask_update="Password of the update key backup" confirm="Anything else stops: "
continue_with() { rm -rf "$files"; cp -R "$1" "$files"; }
seal() { printf '%s\n' "v0.4 $head" "$(cd "$files" && shasum -a 256 Proofly.dmg appcast.xml)" > "$files/release.txt"; }  # what a program that changes the files would do too

if [ "$part" = checks ]; then
# --- Running programs

bots() { PATH=$dir/tools:$PATH scripts/running-bots.sh "$@"; }
[ -z "$(bots)" ] || fail "a Mac without bots: $(bots)"
is_found() { [ "$(bots 99)" = "$1" ] || fail "$2: $(bots 99)"; clean_mac; }
echo " 80 1 /Applications/Orca.app/Contents/MacOS/Orca" >> "$dir/processes/paths"; is_found "80 /Applications/Orca.app/Contents/MacOS/Orca" "Orca"
echo " 81 1 /Users/x/.local/bin/claude" >> "$dir/processes/paths"; is_found "81 /Users/x/.local/bin/claude" "claude"
echo " 82 1 node" >> "$dir/processes/paths"; echo " 82 node /opt/homebrew/bin/codex --secret" >> "$dir/processes/arguments"; is_found "82 node" "an agent in node"
echo " 83 1 /opt/homebrew/bin/watcher" >> "$dir/processes/paths"; echo " 83 watcher ORCA_SESSION=1" >> "$dir/processes/variables"; is_found "83 /opt/homebrew/bin/watcher" "a program started by a bot"
echo " 84 1 /bin/sleep" >> "$dir/processes/paths"; printf 'p84\nfcwd\nn/Users/x/orca/workspaces/a\n' >> "$dir/processes/folders"; is_found "84 /bin/sleep" "a program in a folder of a bot"
echo " 99 1 /bin/bash" >> "$dir/processes/paths"; echo " 99 /bin/bash /Users/x/claude-test/release.sh" >> "$dir/processes/arguments"; is_found "" "the command itself"
ok "Orca, agents and programs they left behind are found, the owner's Proofly and its model server are not"

fi
if [ "$part" = dry-run ]; then
# --- The dry run, with the script as it is

if [ -d .build ]; then mkdir "$dir/plain/.build"; for archive in .build/llama-*.tar.gz; do [ ! -f "$archive" ] || cp "$archive" "$dir/plain/.build/"; done; fi
PATH=$dir/tools:$PATH "$dir/plain/scripts/release.sh" --dry-run > "$dir/log" 2>&1 < /dev/null || fail "the dry run"
shows "The dry run is finished" "the dry run"
shows "A real release would stop here. This is commit" "the dry run"
if grep -qE "PRIVATE KEY|UPDATE_KEY=" "$dir/log"; then fail "the dry run shows a key"; fi
unchanged_github "the dry run"
nothing_left "the dry run"
[ "$(ls "$dir/plain-dry-run-files" | tr '\n' ' ')" = "Proofly.dmg appcast.xml release.txt " ] || fail "the dry run made other files"
[ -z "$(git -C "$dir/plain" status --porcelain)" ] && [ ! -e "$dir/plain/build" ] || fail "the dry run changed the checkout"
ok "the dry run makes all files, uploads nothing and leaves no key"
continue_with "$dir/plain-dry-run-files"
seal
stops "is not signed as Proofly" "files of a dry run cannot be uploaded" --continue --
unchanged_github "files of a dry run"

fi
if [ "$part" = checks ]; then
# --- What stops a release before it asks for a password

if PATH=$dir/tools:$PATH "$repo/scripts/release.sh" "${release[@]}" > "$dir/log" 2>&1 < <(printf '%s\n' "$password" "$update_password"); then fail "it runs without a terminal"; fi
shows "Run this yourself in Terminal" "without a terminal"
ok "a release without a terminal stops"
echo " 80 1 /Applications/Orca.app/Contents/MacOS/Orca" >> "$dir/processes/paths"
stops "80 /Applications/Orca.app" "a release while Orca runs stops" "${release[@]}" --
clean_mac
echo "// changed" >> "$repo/Sources/Proofly/main.swift"
stops "Sources/Proofly/main.swift" "a changed file stops it" "${release[@]}" --
git -C "$repo" checkout -q Sources
git -C "$repo" update-index --assume-unchanged scripts/release.sh
echo "# changed" >> "$repo/scripts/release.sh"
stops "scripts/release.sh" "so does a change in the command that Git was told to ignore" "${release[@]}" --
git -C "$repo" update-index --no-assume-unchanged scripts/release.sh
git -C "$repo" checkout -q scripts
touch "$repo/.DS_Store"
stops ".DS_Store" "so does a hidden file that Git ignores" "${release[@]}" --
rm "$repo/.DS_Store"
git -C "$repo" rev-parse HEAD~1 > "$github/main"
stops "but main on GitHub is" "a commit that is not main stops it" "${release[@]}" --
reset_github
for ci in '[]' "[{\"head_sha\":\"$head\",\"status\":\"completed\",\"conclusion\":\"failure\"}]" "[{\"head_sha\":\"$head\",\"status\":\"in_progress\",\"conclusion\":null}]"; do
    echo "{\"workflow_runs\":$ci}" > "$github/ci.json"
    stops "CI has not" "missing, failed or unfinished CI stops it" "${release[@]}" --
done
reset_github
good_head=$head
for fingerprint in 'H"THE-FINGERPRINT-COMES-WITH-THE-FIRST-RELEASE"' "H\"$(sed -n 's/^Certificate SHA-1: *//p' "$dir/other/public.txt")\"" "missing"; do
    use_fingerprint "$fingerprint"
    commit "another fingerprint"
    head=$(git -C "$repo" rev-parse HEAD)
    reset_github
    stops "The fingerprint in README.md is missing, or is not the one" "a README with the fingerprint $fingerprint stops it" "${release[@]}" --
    git -C "$repo" reset -q --hard "$good_head"
done
head=$good_head
reset_github
git -C "$repo" push -q "$dir/origin" HEAD:refs/tags/v0.5
stops "is not higher than" "a version that does not increase stops it" "${release[@]}" --
reset_github
echo '[{"id":7,"tag_name":"v0.4","draft":true,"body":"","assets":[]}]' > "$github/releases.json"
stops "A release or draft v0.4 already exists" "an existing draft of the version stops it" "${release[@]}" --
reset_github
echo '{"enabled":false}' > "$github/immutable.json"
stops "Immutable releases are off" "it stops while immutable releases are off" "${release[@]}" --
rm "$github/immutable.json"
stops "Immutable releases are off" "it stops if the setting cannot be read" "${release[@]}" --
reset_github
touch "$github/down"
stops "GitHub does not answer" "it stops if GitHub does not answer" "${release[@]}" --
reset_github
unchanged_github "a refused release"

fi
if [ "$part" = release ]; then
# --- A release

# Also types ahead, while the first answer is still being checked.
in_terminal "$repo/scripts/release.sh" "${release[@]}" -- "$ask" "wrong password" "Try again" "" "$ask" "$password" "$ask_update" "$password" "Try again" "$update_password" "$confirm" "no" || fail "a release"
shows "Stopped. Nothing was uploaded" "a release"
shows "keychain with the certificate is deleted" "a release"
if grep -qF -e "$password" -e "$update_password" -e "PRIVATE KEY" "$dir/log"; then fail "a password or key was shown"; fi
[ "$(grep -nF "Getting Sparkle's tools" "$dir/log" | head -1 | cut -d: -f1)" -lt "$(grep -nF "$ask_update" "$dir/log" | head -1 | cut -d: -f1)" ] || fail "the update key is opened before Sparkle's tools are there"
nothing_left "a release"
unchanged_github "a release without the confirmation"
[ -z "$(git -C "$repo" status --porcelain --ignored)" ] || fail "a release changed the checkout"
ok "a release makes all files, lets a mistyped password be typed again, shows no secret and uploads nothing without the confirmation"
sum=$(shasum -a 256 "$files/Proofly.dmg" | cut -d' ' -f1)
shows "$sum" "the summary"
stops "already has finished files" "finished files are not replaced" "${release[@]}" --

fi
if [ "$part" = interrupt ] || [ "$part" = key ]; then
# --- Interrupted, or stopped by a wrong key

touch "$dir/slow"
signing="Opened the certificate. Signing."
if [ "$part" = interrupt ]; then
stops "" "Ctrl-C while the keychain is open leaves no keychain" "${release[@]}" -- "$ask" "$password" "$signing" CTRL-C
patience=15 stops "" "closing the Terminal leaves none" "${release[@]}" -- "$ask" "$password" "$signing" CLOSE
patience=15 stops "" "kill -9 leaves none" "${release[@]}" -- "$ask" "$password" "$signing" KILL
stops "" "Ctrl-Z does not stop the command with an open keychain" "${release[@]}" -- "$ask" "$password" "$signing" CTRL-Z "keychain with the certificate is deleted" "" "$ask_update" CTRL-C
else
rm "$dir/slow"
stops "" "Ctrl-C at the password leaves nothing" "${release[@]}" -- "$ask" CTRL-C
stops "does not have the certificate" "a wrong certificate stops it" "$dir/other/proofly-certificate.backup" "$update" -- "$ask" "$password"
stops "changed before it was signed" "a change in the app while the password is typed stops it" "${release[@]}" -- \
    "$ask" "RUN for file in $dir/tmp/proofly-release-run.*/source/build/release.unfinished/Proofly.app/Contents/Resources/AppIcon.icns; do echo x >> \"\$file\"; done" "" "$password"
fi
[ ! -e "$files" ] || fail "an interrupted release left finished files"
unchanged_github "an interrupted release"

fi
if [ "$part" = files ]; then
# --- Files that must not be uploaded

make_release
echo x >> "$files/Proofly.dmg"
stops "changed after they were made" "a changed disk image stops it" --continue --
seal
stops "must not be uploaded" "also if its saved checksum was changed too" --continue --
continue_with "$dir/good"
sed -i '' 's/0\.4/0.5/' "$files/appcast.xml"
seal
stops "The feed is not signed" "so does a changed feed" --continue --

# A test build, made with the same keys
mkdir "$dir/test" "$dir/test-files"
git clone -q "$dir/origin" -b main "$dir/test/proofly" 
git -C "$dir/test/proofly" remote set-url origin "$dir/origin"
test_feed=https://example.com/appcast.xml
CERTIFICATE_BACKUP=$certificate RELEASE_KEYCHAIN=$dir/test/release.keychain-db "$dir/test/proofly/build.sh" --release --test-feed $test_feed > "$dir/log" 2>&1 < <(printf '%s\n' "$password") || fail "the test build"
if "$dir/test/proofly/scripts/make-disk-image.sh" "$dir/test/proofly/build/release/Proofly.app" "$dir/test-files/Proofly.dmg" > "$dir/log" 2>&1; then fail "a disk image of a test build"; fi
shows "is a test build" "the disk image of a test build"
"$dir/test/proofly/scripts/make-disk-image.sh" --test-feed $test_feed "$dir/test/proofly/build/release/Proofly.app" "$dir/test-files/Proofly.dmg" > "$dir/log" 2>&1 || fail "the disk image of the test build"
printf '%s\n' "$update_password" |
    "$dir/test/proofly/scripts/make-feed.sh" --test-feed $test_feed "$dir/test-files" https://github.com/ayudovin/proofly/releases/download/v0.4 "$update" > "$dir/log" 2>&1 || fail "the feed of the test build"
continue_with "$dir/test-files"
seal
stops "is a test build" "a build with a test feed address cannot be uploaded" --continue --

unchanged_github "a refused upload"

fi
if [ "$part" = continue ]; then
# --- Continuing with finished files

make_release
echo " 81 1 /Users/x/.local/bin/claude" >> "$dir/processes/paths"
stops "81 /Users/x/.local/bin/claude" "it does not continue while a bot runs" --continue --
clean_mac
echo '{"enabled":false}' > "$github/immutable.json"
stops "Immutable releases are off" "nor while immutable releases are off" --continue --
reset_github
git -C "$repo" rev-parse HEAD~1 > "$github/main"
stops "but main on GitHub is" "nor if main has moved" --continue --
reset_github
echo '{"workflow_runs":[]}' > "$github/ci.json"
stops "CI has not run" "nor without CI" --continue --
reset_github
git -C "$repo" push -q "$dir/origin" HEAD~1:refs/tags/v0.4
stops "is on $(git -C "$repo" rev-parse HEAD~1), not on" "nor if the tag is on another commit" --continue --
reset_github
echo '[{"id":7,"tag_name":"v0.4","draft":true,"body":"Something else","assets":[]}]' > "$github/releases.json"
stops "not for these files" "nor if there is a draft for other files" --continue --
reset_github
unchanged_github "a refused upload"
in_terminal "$repo/scripts/release.sh" --continue -- "$confirm" "v0.3" || fail "stopping again"
unchanged_github "another answer than the version"
shows "$sum" "the summary when continuing"
ok "continuing shows the same checksum, and another answer uploads nothing"
echo '{"enabled":false}' > "$dir/off.json"
stops "Immutable releases are off" "the checks are repeated after the confirmation" --continue -- "$confirm" "v0.4" &
job=$!
for _ in $(seq 300); do ! grep -qF "$confirm" "$dir/log" 2>/dev/null || break; sleep 0.1; done
cp "$dir/off.json" "$github/immutable.json"
wait $job || exit 1
unchanged_github "an upload with the setting off"
reset_github

fi
if [ "$part" = upload ]; then
# --- The upload

make_release
touch "$github/fail-appcast.xml"
stops "nothing is public" "a failed upload stops" --continue -- "$confirm" "v0.4"
[ "$(jq -c '.[] | [.tag_name, .draft, (.assets | map([.name, .state]))]' "$github/releases.json")" = '["v0.4",true,[["Proofly.dmg","uploaded"],["appcast.xml","starter"]]]' ] || fail "a failed upload left something else than a draft"
[ "$(git -C "$dir/origin" rev-parse v0.4)" = "$head" ] || fail "the tag is on another commit"
ok "it leaves only a draft"
rm -rf "$files"
stops "The tag v0.4 already exists" "a new release of the same version stops then" "${release[@]}" --
continue_with "$dir/good"
rm "$github/fail-appcast.xml"
in_terminal "$repo/scripts/release.sh" --continue -- "$confirm" "v0.4" || fail "continuing after a failed upload"
shows "The draft v0.4 is complete" "continuing"
nothing_left "an upload"
[ "$(grep -c "upload Proofly.dmg" "$github/changes") $(grep -c "POST /releases" "$github/changes") $(grep -c "POST /git/refs" "$github/changes")" = "1 1 1" ] || fail "something was uploaded or made twice"
[ "$(jq -c '[.[] | [.tag_name, .draft, .target_commitish, (.assets | map([.name, .state]))]]' "$github/releases.json")" = "[[\"v0.4\",true,\"$head\",[[\"Proofly.dmg\",\"uploaded\"],[\"appcast.xml\",\"uploaded\"]]]]" ] || fail "the draft is wrong: $(cat "$github/releases.json")"
jq -r '.[0].body' "$github/releases.json" | grep -qxF "Proofly was tested only on macOS 27.3.1. It can be opened on macOS 15 or later, but may not work correctly there." || fail "the notes lack the approved wording"
if grep -vE '^(upload |POST /git/refs$|POST /releases$|DELETE /releases/assets/)' "$github/changes"; then fail "it changed something else on GitHub"; fi
ok "continuing completes the same draft with the same files, and does not publish it"
jq 'map(.draft = false)' "$github/releases.json" > "$dir/published" && cp "$dir/published" "$github/releases.json"
stops "is already published" "a published version is never touched" --continue --
reset_github
touch "$github/corrupt-Proofly.dmg"
stops "Proofly.dmg in the draft v0.4 is not the file on this Mac" "a file that changed on the way stops it" --continue -- "$confirm" "v0.4"
[ "$(jq -r '.[].draft' "$github/releases.json")" = true ] || fail "it was published"
fi
[ "$before" = "$(keychain_settings || true)" ] || fail "the keychain settings changed"
ok "the default keychain and the search list are unchanged"
echo "finished"
