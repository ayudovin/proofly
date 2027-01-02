#!/bin/bash
# Builds, signs, checks and uploads one release. For the owner, in their own Terminal. See docs/releasing.md for what to do before.
#
#   release.sh <certificate backup> <update key backup>    makes the files, shows them, and uploads them as a draft after a confirmation
#   release.sh --continue                                  uploads files that this command made earlier. Needs no password.
#   release.sh --check-published                           compares the published release with those files. Needs no login.
#   release.sh --dry-run                                   makes the files with throwaway keys. Never uploads.
#   release.sh --change-update-key <certificate backup> <old update key backup>    only for the one release that changes the update key
#
# Never publishes: the owner does that on GitHub. Stops at the first failure. Nothing here can skip a check. The dry run shows where a
# real release would stop, and goes on. The checks catch mistakes, not an attack: a changed copy of this script could leave them out.
# Passwords are read only by release-keys.sh, and the two private keys are never open at the same time. Until both are closed, only programs
# of macOS and its command line tools run, and GitHub is asked without a login. gh, which has the login, comes after that.
set -euo pipefail
set +xva  # no tracing, which would print passwords, and no automatic export to other programs
umask 077
REPOSITORY=ayudovin/proofly
ADDRESS=https://github.com/$REPOSITORY
fail() { echo "$1" >&2; exit 1; }
usage() { /usr/bin/sed -n '4,8s/^# *//p' "$0" >&2; exit 1; }

# A small fixed environment, as in build.sh. gh is the only program from elsewhere.
change=
if [ "${1-}" = --change-update-key ]; then change=$1; shift; case "${1-}" in -*) usage ;; esac; fi
if [ "${1-}" != --fixed-environment ]; then
    files=()
    case "${1-}:$#" in
        --continue:1|--check-published:1|--dry-run:1) files=("$1") ;;
        -*|:*) usage ;;
        *:2) for file in "$@"; do case "$file" in /*) files+=("$file") ;; *) files+=("$PWD/$file") ;; esac; done ;;
        *) usage ;;
    esac
    exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" TERM="${TERM:-dumb}" \
        GH="$(command -v gh || true)" GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL=/dev/null \
        GIT_ATTR_NOSYSTEM=1 XDG_CONFIG_HOME=/dev/null GH_CONFIG_DIR="${GH_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/gh}" \
        GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0 CHANGE_UPDATE_KEY="$change" \
        /bin/bash "$(cd "$(/usr/bin/dirname "$0")" && pwd -P)/release.sh" --fixed-environment "${files[@]}"
fi
shift
unset PASSWORD
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$ROOT"
DRY_RUN= CONTINUE= PUBLISHED= CERTIFICATE_FILE= UPDATE_KEY_FILE=
FILES=$ROOT-files  # next to the checkout, which must stay exactly as on GitHub
case "$1" in
    --dry-run) DRY_RUN=1 FILES=$ROOT-dry-run-files ;;
    --continue) CONTINUE=1 ;;
    --check-published) PUBLISHED=1 ;;
    *) CERTIFICATE_FILE=$1 UPDATE_KEY_FILE=$2 ;;
esac
[ -n "$DRY_RUN" ] || { [ -t 0 ] && [ -t 1 ] && [ -t 2 ]; } || fail "Run this yourself in Terminal. It takes passwords and the confirmation only from there."

# --- What is removed at the end, also after an error, Ctrl-C or a closed Terminal

work=$(mktemp -d "${TMPDIR%/}/proofly-release-run.XXXXXX")
export TMPDIR=$work/tmp  # so that nothing of the programs below stays behind either
. ./scripts/new-caches.sh
remove_run() {  # the folder of a run, with its keychain. Prints nothing: the Terminal may be gone.
    [ ! -e "$1/key/release.keychain-db" ] || security lock-keychain "$1/key/release.keychain-db" > /dev/null 2>&1 || true
    rm -rf "$1/key" 2> /dev/null || true
    remove_with_caches "$1" 2> /dev/null || true
}
terminal=
show_typing() { [ -z "$terminal" ] || stty "$terminal" 2> /dev/null || true; terminal=; }
trap 'remove_run "$work"; show_typing' EXIT
trap 'exit 1' INT TERM HUP QUIT PIPE
trap '' TSTP  # Ctrl-Z would leave the keychain open for as long as the command sleeps
mkdir "$work/tmp" "$work/key" "$work/out"
echo $$ > "$work/pid"
use_new_caches "$work/new-caches"  # also for the scripts below, except build.sh, which makes its own
# After kill -9, no trap runs. This waits outside of the group of programs that Ctrl-C reaches, and then stops and removes what is left.
set -m
(
    trap '' INT TERM HUP QUIT
    trap - EXIT
    while kill -0 $$; do sleep 1; done
    if [ -d "$work" ]; then
        pkill -TERM -f "$work" || true
        remove_run "$work"
        sleep 2
        pkill -KILL -f "$work" || true
        remove_run "$work"
    fi
) < /dev/null > /dev/null 2>&1 &
set +m
for old in "$(dirname "$work")"/proofly-release-run.*; do  # of a run that was killed together with its watcher
    [ -f "$old/pid" ] && [ -O "$old" ] && ! kill -0 "$(cat "$old/pid")" 2> /dev/null || continue
    remove_run "$old"
    [ ! -e "$old" ] || fail "An earlier run was killed and left $old. Delete it: it may hold the release certificate."
    echo "Removed what an earlier run left behind."
done
caffeinate -i -w $$ < /dev/null > /dev/null 2>&1 &  # the keychain locks when the Mac sleeps

# --- Checks. Each stops a real release.

KEPT=
check() {  # what is checked, command
    local what=$1 output; shift
    if output=$("$@" 2>&1); then echo "ok    $what"; return; fi
    [ -n "$DRY_RUN" ] || fail "Stopped. $output$KEPT"
    echo "note  A real release would stop here. $output"
}
github() { "$GH" api -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }  # with the login. Never before both keys are closed.
public() {  # path, filter for jq. What everyone can read.
    curl -q -fsS --proto =https --max-time 60 -H "X-GitHub-Api-Version: 2022-11-28" "https://api.github.com/repos/$REPOSITORY/$1" | jq -r "$2"
}
on_origin() {  # full name of a branch or tag. Prints its commit, or nothing. A tag that points to something else than a commit never matches.
    local found
    found=$(git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=60 ls-remote origin "$1") || return 1
    printf '%s\n' "$found" | awk -v name="$1" '$2 == name { print $1 }'
}

no_bots() {
    local found
    found=$(scripts/running-bots.sh $$) || fail "The running programs could not be listed."
    [ -z "$found" ] || fail "These programs are bots, or were started by one. Quit them first, see docs/releasing.md:"$'\n'"$found"
}

only_this_terminal() {
    local terminal found
    terminal=$(tty) || return 0
    found=$({ /bin/ps -axo pid=,ppid=,comm=; echo; /bin/ps -t "${terminal#/dev/}" -o pid=; /usr/sbin/lsof -w -t "$terminal" || true; } | awk -v asks=$$ '
        NF == 0 { list = 1; next }
        !list { parent[$1] = $2; pid = $1; $1 = $2 = ""; sub(/^ +/, ""); name[pid] = $0; next }
        $1 in parent { uses[$1] = 1 }
        function above(low, high,  i) { for (i = 0; low > 1 && i < 100; i++) { if (low == high) return 1; low = parent[low] } return 0 }
        END { for (pid in uses) if (!above(pid, asks) && !above(asks, pid)) print pid, name[pid] }')
    [ -z "$found" ] || fail "Other programs use this Terminal window too. Restart the Mac and start clean again, see docs/releasing.md:"$'\n'"$found"
}

new_checkout() {  # no Git hooks, and no settings that a new clone does not have
    local folder found
    folder=$(git rev-parse --git-common-dir)
    found=$(git config --local --list --name-only | grep -vxE 'core\.(repositoryformatversion|filemode|bare|logallrefupdates|ignorecase|precomposeunicode)|extensions\.(objectformat|refstorage)|remote\.origin\.(url|fetch)|branch\..*\.(remote|merge)' || true
        [ ! -d "$folder/hooks" ] || find "$folder/hooks" ! -type d ! -name '*.sample'
        [ ! -e "$folder/info/attributes" ] || echo "$folder/info/attributes")
    [ -z "$found" ] || fail "This checkout has Git settings or hooks that a new one does not have. Start clean again with a new download, see docs/releasing.md:"$'\n'"$found"
}

on_github() {  # the checkout is the commit that is main on GitHub now
    local main
    case "$(git config --local --get remote.origin.url)" in "$ADDRESS"|"$ADDRESS.git") ;; *) fail "The origin of this checkout is not $ADDRESS." ;; esac
    main=$(on_origin refs/heads/main) || fail "The commit of main on GitHub could not be read."
    [ "$main" = "$COMMIT" ] || fail "This is commit $COMMIT, but main on GitHub is $main."
}

can_upload() {
    [ -n "$GH" ] || fail "This needs the command line tool gh."
    [ "$(github "repos/$REPOSITORY" --jq .permissions.push)" = true ] || fail "GitHub does not answer, or gh is not logged in with an account that can upload to $REPOSITORY. See gh auth status."
}

files_in_commit() { git -c core.quotePath=false ls-tree -r "$COMMIT"; }
files_on_disk() {  # in the same form. Reads every file again, and does not ask Git which ones changed or are ignored.
    local files hashes
    find . -path ./.git -prune -o -type l -print | sed 's|^\./||' | while IFS= read -r file; do
        printf '120000 blob %s\t%s\n' "$(readlink -n "$file" | git hash-object --stdin)" "$file"
    done
    files=$(find . -path ./.git -prune -o ! -type d ! -type l -print | sed 's|^\./||')
    # All at once, because one call for each file takes long. That gives nothing if one of them cannot be read.
    hashes=$(printf '%s\n' "$files" | git hash-object --no-filters --stdin-paths 2> /dev/null) ||
        hashes=$(printf '%s\n' "$files" | while IFS= read -r file; do git hash-object --no-filters -- "$file" || echo unreadable; done)
    paste <(printf '%s\n' "$hashes") <(printf '%s\n' "$files") | while IFS=$'\t' read -r hash file; do
        mode=100644
        [ ! -x "$file" ] || mode=100755
        printf '%s blob %s\t%s\n' "$mode" "$hash" "$file"
    done
}
unchanged_files() {
    local different
    different=$(diff <(files_in_commit | sort) <(files_on_disk | sort) | sed -n 's/^[<>][^	]*	//p' | sort -u | head -20)
    [ -z "$different" ] || fail "These files are missing, changed or not part of the commit, so download main again into a new folder:"$'\n'"$different"
}

readme_fingerprint() {  # People check their copy with it.
    local certificate found
    certificate=$(sed -n 's/^CERTIFICATE_SHA1=//p' release-certificate.env)
    [ ${#certificate} = 40 ] || fail "release-certificate.env does not name the release certificate yet, see docs/releasing.md."
    found=$(grep -o 'certificate leaf = H"[^"]*"' README.md | sed 's/.*H"//; s/"$//' || true)
    [ "$found" = "$certificate" ] || fail "The fingerprint in README.md is missing, or is not the one in release-certificate.env. It has: ${found:-none}"
}

update_key_follows() {  # The release has the update key of the last one, or changes from that one on purpose. Needs the tags from check-build-number.sh.
    local tag build last=0 key=
    for tag in $(git for-each-ref --format='%(refname)' 'refs/releases/v*'); do
        [ "$tag" != "refs/releases/$TAG" ] || continue  # of an interrupted upload
        build=$(git show "$tag:version.env" | value_of BUILD)
        [ "$build" -gt "$last" ] || continue
        last=$build key=$(git show "$tag:update.env" | value_of UPDATE_PUBLIC_KEY)
    done
    if [ -z "$UPDATE_KEY_CHANGE" ]; then
        [ -z "$CHANGE_UPDATE_KEY" ] || fail "UPDATE_KEY_CHANGE_FROM in update.env is empty, so this release does not change the update key."
        [ -z "$key" ] || [ "$key" = "$UPDATE_PUBLIC_KEY" ] || fail "update.env has another public update key than the last release. Installed copies would refuse this update. See \"Change the update key\" in docs/releasing.md."
        return
    fi
    [ -n "$CHANGE_UPDATE_KEY" ] || fail "update.env changes the update key. That needs --change-update-key, see docs/releasing.md. If the last release did that, empty UPDATE_KEY_CHANGE_FROM."
    [ -n "$key" ] && [ "$key" != "$UPDATE_PUBLIC_KEY" ] && { [ "$UPDATE_KEY_CHANGE" = lost ] || [ "$UPDATE_KEY_CHANGE" = "$key" ]; } ||
        fail "UPDATE_KEY_CHANGE_FROM in update.env must be the public update key of the last release, and UPDATE_PUBLIC_KEY a new one. The last release has: ${key:-none}"
}

ci_passed() {
    local runs
    runs=$(public "actions/workflows/ci.yml/runs?head_sha=$COMMIT&branch=main&event=push&per_page=100" \
        '.workflow_runs[] | "\(.head_sha) \(.status) \(.conclusion)"') || fail "The CI results could not be read."
    [ -n "$runs" ] || fail "CI has not run for $COMMIT on main."
    [ -z "$(printf '%s\n' "$runs" | grep -vxF "$COMMIT completed success" || true)" ] || fail "CI has not passed for $COMMIT on main."
}

immutable() {
    [ "$(github "repos/$REPOSITORY/immutable-releases" --jq .enabled)" = true ] || fail "Immutable releases are off in $REPOSITORY, or the setting cannot be read. Turn them on in its settings on GitHub."
}

tag_commit() { on_origin "refs/tags/$TAG" || fail "The tags could not be read."; }
releases() {  # number and state of each release and draft with this tag
    github --paginate "repos/$REPOSITORY/releases?per_page=100" --jq ".[] | select(.tag_name == \"$TAG\") | \"\(.id) \(.draft)\"" || fail "The releases could not be read."
}
nothing_there() {  # Every published release has a tag. A draft without one is found when the keys are closed.
    local found
    found=$(tag_commit) || exit 1
    [ -z "$found" ] || fail "The tag $TAG already exists on GitHub. It is never replaced. If this command made it and the upload failed, run it with --continue."
}

# The notes hold the commit and the checksums, so a draft with exactly these notes is for exactly these files.
notes() {
    cat <<N
Proofly was tested only on macOS 27.3.1. It can be opened on macOS 15 or later, but may not work correctly there.

Built from $COMMIT.

SHA-256:
\`\`\`
$SUMS
\`\`\`
N
}
draft_of_these_files() {  # prints the number of the draft, or nothing if there is none yet. Stops at any other release, and at any other file.
    local found id remote_id state name
    found=$(tag_commit) || exit 1
    [ -z "$found" ] || [ "$found" = "$COMMIT" ] || fail "The tag $TAG on GitHub is on $found, not on $COMMIT. It is never replaced."
    found=$(releases) || exit 1
    [ -n "$found" ] || return 0
    id=${found%% *}
    [ "$found" = "$id true" ] || fail "$TAG is already published, or has more than one draft. It is never replaced."
    [ "$(github "repos/$REPOSITORY/releases/$id" --jq .body | tr -d '\r')" = "$(notes)" ] || fail "There is a draft $TAG on GitHub that is not for these files, or its text was changed. It is never replaced."
    found=$(github "repos/$REPOSITORY/releases/$id/assets" --jq '.[] | "\(.id) \(.state) \(.name)"') || fail "The files of the draft could not be read."
    while read -r remote_id state name; do
        [ -n "$remote_id" ] || continue
        case "$name" in Proofly.dmg|appcast.xml) ;; *) fail "The draft $TAG has another file, $name." ;; esac
        [ "$state" = uploaded ] || continue  # an interrupted upload
        same_file "$remote_id" "$name" || fail "$name in the draft $TAG is not the file on this Mac. Do not publish that draft."
    done <<< "$found"
    echo "$id"
}
sum_of() { shasum -a 256 | cut -d' ' -f1; }
sum_in_list() { printf '%s\n' "$SUMS" | sed -n "s/  $1\$//p"; }  # name of the file
same_file() {  # number of the uploaded file, name. Downloads it again, so this does not depend on what GitHub says about it.
    [ "$(github -H "Accept: application/octet-stream" "repos/$REPOSITORY/releases/assets/$1" | sum_of)" = "$(sum_in_list "$2")" ]
}

# Everything that can have changed while the command waited for the owner
still_right() {
    check "no bot is running, as far as this can be seen" no_bots
    check "every file here is the same as in the commit" unchanged_files
    check "README.md has the fingerprint of the release certificate" readme_fingerprint
    check "the commit is main on GitHub" on_github
    check "CI has passed for this commit" ci_passed
    with_login
    check "version $VERSION ($BUILD) is higher than every release" scripts/check-build-number.sh "$COMMIT"
}
with_login() {
    check "gh is logged in and can upload" can_upload
    check "published releases cannot be changed" immutable
    [ -n "$DRY_RUN" ] || check "nothing on GitHub is in the way" draft_of_these_files
}

read_files() {  # sets SUMS from release.txt, and checks the files. The signatures count, because any program could change both the files and release.txt.
    [ -f "$FILES/release.txt" ] || fail "There are no finished files in $FILES."
    [ "$(sed -n 1p "$FILES/release.txt")" = "$TAG $COMMIT" ] || fail "The files in $FILES are for another version or commit."
    SUMS=$(sed 1d "$FILES/release.txt")
    unchanged_result
    scripts/check-release-files.sh "$FILES" "$ADDRESS/releases/download/$TAG" || fail "The finished files must not be uploaded."
    unchanged_result
}
unchanged_result() {
    [ "$(cd "$FILES" && shasum -a 256 Proofly.dmg appcast.xml)" = "$SUMS" ] || fail "The finished files in $FILES changed after they were made. Delete the folder and start again."
}

# What the owner sees on GitHub, besides what draft_of_these_files compares: the title, that it is no pre-release, exactly two files, and the tag
has_files() { [ "$(github "repos/$REPOSITORY/releases/$1/assets" --jq '.[] | "\(.state) \(.name)"' | sort | tr '\n' ' ')" = "uploaded Proofly.dmg uploaded appcast.xml " ]; }
is_complete() {  # number of the draft
    has_files "$1" && [ "$(github "repos/$REPOSITORY/releases/$1" --jq '"\(.name) \(.prerelease)"')" = "Proofly $VERSION false" ] && [ "$(tag_commit)" = "$COMMIT" ]
}

is_published() {  # the same for the published release, without a login, and also what installed copies get
    local found name
    [ "$(tag_commit)" = "$COMMIT" ] || fail "The tag $TAG on GitHub is not on $COMMIT."
    found=$(public "releases/tags/$TAG" .) || fail "$TAG is not published, or GitHub does not answer."
    [ "$(printf '%s' "$found" | jq -r '"\(.name) \(.draft) \(.prerelease)"')" = "Proofly $VERSION false false" ] || fail "The release has another title, or is a pre-release."
    [ "$(printf '%s' "$found" | jq -r .body | tr -d '\r')" = "$(notes)" ] || fail "The text of the release was changed."
    [ "$(printf '%s' "$found" | jq -r '.assets[] | "\(.state) \(.name)"' | sort | tr '\n' ' ')" = "uploaded Proofly.dmg uploaded appcast.xml " ] || fail "The release does not have exactly the two files Proofly.dmg and appcast.xml."
    for name in Proofly.dmg appcast.xml; do
        [ "$(curl -q -fsSL --proto =https --max-time 600 "$ADDRESS/releases/download/$TAG/$name" | sum_of)" = "$(sum_in_list "$name")" ] || fail "$name in the release is not the file on this Mac."
    done
    [ "$(public releases/latest .tag_name)" = "$TAG" ] || fail "GitHub does not show $TAG as the latest release, so installed copies do not find it."
    [ "$(curl -q -fsSL --proto =https --max-time 60 "$UPDATE_FEED" | sum_of)" = "$(sum_in_list appcast.xml)" ] || fail "Installed copies get another feed from $UPDATE_FEED. Try again in some minutes."
}

# --- Upload

upload() {
    local id found remote_id state name
    [ -z "$DRY_RUN" ] || fail "A dry run never uploads."
    id=$(draft_of_these_files) || exit 1
    if [ -z "$(tag_commit)" ]; then
        github --method POST "repos/$REPOSITORY/git/refs" -f ref="refs/tags/$TAG" -f sha="$COMMIT" --silent || fail "The tag could not be made."
        echo "Added the tag $TAG."
    fi
    if [ -z "$id" ]; then
        notes > "$work/notes"
        id=$(github --method POST "repos/$REPOSITORY/releases" -f tag_name="$TAG" -f target_commitish="$COMMIT" -f name="Proofly $VERSION" \
            -F body=@"$work/notes" -F draft=true --jq .id) || fail "The draft could not be made."
        echo "Made the draft."
    fi
    # What an interrupted upload left is no complete file. Only that is removed.
    found=$(github "repos/$REPOSITORY/releases/$id/assets" --jq '.[] | "\(.id) \(.state) \(.name)"') || fail "The files of the draft could not be read."
    while read -r remote_id state name; do
        [ -z "$remote_id" ] || [ "$state" = uploaded ] || github --method DELETE "repos/$REPOSITORY/releases/assets/$remote_id" --silent || fail "An incomplete file could not be removed from the draft."
    done <<< "$found"
    for name in Proofly.dmg appcast.xml; do
        [ -z "$(printf '%s\n' "$found" | grep " uploaded $name\$" || true)" ] || { echo "$name is already in the draft."; continue; }
        "$GH" release upload "$TAG" "$FILES/$name" --repo "$REPOSITORY" || fail "$name could not be uploaded."
    done
    # Compares every file again, also those from an earlier try.
    [ "$(draft_of_these_files)" = "$id" ] && is_complete "$id" || fail "The draft $TAG is not complete, or was changed. Do not publish it."
}

summary() {
    cat <<S

Proofly $VERSION ($BUILD), commit $COMMIT
Files:        $FILES
Proofly.dmg:  $(sum_in_list Proofly.dmg)
appcast.xml:  $(sum_in_list appcast.xml)
S
    case "$UPDATE_KEY_CHANGE" in
        "") ;;
        lost) echo "THIS RELEASE HAS A NEW UPDATE KEY. Installed copies will not get it." ;;
        *) echo "THIS RELEASE CHANGES THE UPDATE KEY. The next one needs the new key." ;;
    esac
}

draft_is_ready() {
    cat <<S

The draft $TAG is complete, and its title, text, tag and two files are right. It is not public yet.
Compare both checksums with your note, here and on $ADDRESS/releases, and publish it there.
If some time has passed since this check, run it again first: ./scripts/release.sh --continue
After publishing, run: ./scripts/release.sh --check-published
S
}

confirm_and_upload() {
    local answer
    summary
    cat <<S

Note down both checksums. They must be the same each time you see them, until the release is published.
You can stop now and continue later with: ./scripts/release.sh --continue
S
    printf 'Type %s to add the tag and upload a draft. Anything else stops: ' "$TAG"
    IFS= read -r answer || answer=
    [ "$answer" = "$TAG" ] || { echo "Stopped. Nothing was uploaded, and the files are kept."; exit 0; }
    unchanged_result
    still_right
    (upload) || fail "The upload is not finished, and nothing is public. To try again with the same files: ./scripts/release.sh --continue"
    unchanged_result
    draft_is_ready
}

# --- The steps

git rev-parse --git-dir > /dev/null 2>&1 && [ "$(git rev-parse --show-toplevel)" = "$ROOT" ] || fail "This is not a checkout. Download main with git clone."
COMMIT=$(git rev-parse --verify HEAD)
. ./scripts/version.sh
TAG=v$VERSION
SUMS=
# A dry run gets its own keys later, also while there are no real ones yet.
if [ -n "$DRY_RUN" ]; then UPDATE_KEY_CHANGE=$(value_of UPDATE_KEY_CHANGE_FROM < update.env) UPDATE_PUBLIC_KEY=$(value_of UPDATE_PUBLIC_KEY < update.env)
else . ./scripts/update-settings.sh; fi

if [ -n "$PUBLISHED" ]; then
    read_files
    check "$TAG is published, with the right title, text, tag and two files, and installed copies get its feed" is_published
    summary
    exit
fi
if [ -n "$CONTINUE" ]; then
    read_files
    still_right
    id=$(draft_of_these_files)
    if [ -n "$id" ] && has_files "$id"; then
        is_complete "$id" || fail "The title or the tag of the draft $TAG was changed, or it is a pre-release. Do not publish it."
        summary
        draft_is_ready
        exit
    fi
    confirm_and_upload
    exit
fi

[ ! -e "$FILES" ] || fail "$FILES already has finished files. Delete the folder to start again$([ -n "$DRY_RUN" ] || echo ", or upload them with --continue")."
if [ -z "$DRY_RUN" ]; then
    [ -f "$CERTIFICATE_FILE" ] || fail "There is no backup at $CERTIFICATE_FILE."
    [ -f "$UPDATE_KEY_FILE" ] || fail "There is no backup at $UPDATE_KEY_FILE."
fi
check "no bot is running, as far as this can be seen" no_bots
check "nothing else uses this Terminal window" only_this_terminal
check "the checkout is new" new_checkout
check "every file here is the same as in the commit" unchanged_files
check "README.md has the fingerprint of the release certificate" readme_fingerprint
check "the commit is main on GitHub" on_github
check "CI has passed for this commit" ci_passed
check "GitHub has no tag $TAG" nothing_there
check "version $VERSION ($BUILD) is higher than every release" scripts/check-build-number.sh
check "the update key is the one that installed copies expect" update_key_follows

# A copy of the commit, so that the build writes nothing into this checkout
source=$work/source
git clone -q --no-hardlinks --no-tags "$ROOT" "$source"
git -C "$source" checkout -q --detach "$COMMIT"
git -C "$source" remote set-url origin "$ADDRESS"
mkdir "$source/.build"
for archive in .build/llama-*.tar.gz; do [ ! -f "$archive" ] || cp "$archive" "$source/.build/"; done  # saves a download. build.sh compares its checksum.

if [ -n "$DRY_RUN" ]; then
    # Throwaway keys. Only this copy knows them, so build.sh works as always and no other copy accepts what it makes.
    PASSWORD=$(openssl rand -hex 16)
    CERTIFICATE_FILE=$work/certificate/proofly-certificate.backup UPDATE_KEY_FILE=$work/update/proofly-update-key.backup
    printf '%s\n' "$PASSWORD" "$PASSWORD" | "$source/scripts/release-keys.sh" create-certificate "$work/certificate" > /dev/null
    printf '%s\n' "$PASSWORD" "$PASSWORD" | "$source/scripts/release-keys.sh" create-update-key "$work/update" > /dev/null
    sed -i '' "s|^CERTIFICATE_SHA1=.*|CERTIFICATE_SHA1=$(sed -n 's/^Certificate SHA-1: *//p' "$work/certificate/public.txt")|" "$source/release-certificate.env"
    public_key() { sed -n 's/^Public update key: *//p' "$1/public.txt"; }
    sed -i '' "s|^UPDATE_PUBLIC_KEY=.*|UPDATE_PUBLIC_KEY=$(public_key "$work/update")|" "$source/update.env"
    case "$UPDATE_KEY_CHANGE" in
        "") ;;
        lost) CHANGE_UPDATE_KEY=--change-update-key ;;
        *)  # the feed gets the signature of another throwaway key, in place of the old one
            CHANGE_UPDATE_KEY=--change-update-key UPDATE_KEY_FILE=$work/old/proofly-update-key.backup
            printf '%s\n' "$PASSWORD" "$PASSWORD" | "$source/scripts/release-keys.sh" create-update-key "$work/old" > /dev/null
            sed -i '' "s|^UPDATE_KEY_CHANGE_FROM=.*|UPDATE_KEY_CHANGE_FROM=$(public_key "$work/old")|" "$source/update.env" ;;
    esac
    git -C "$source" -c user.name=dry-run -c user.email=dry-run@example.com -c commit.gpgsign=false commit -qam "Throwaway keys"
    git init -q --bare "$work/origin"  # no earlier releases. The version was compared with the real ones above.
    git -C "$source" remote set-url origin "$work/origin"
fi
with_password() {  # The real passwords come from the terminal.
    if [ -n "$DRY_RUN" ]; then "$@" < <(printf '%s\n' "$PASSWORD"); else "$@"; fi
}

# Until both passwords have been used, nothing that is typed is shown, also between the questions.
[ -n "$DRY_RUN" ] || { terminal=$(stty -g); stty -echo; }
echo "Building. This takes a few minutes, and then asks for the password of the certificate."
with_password /usr/bin/env CERTIFICATE_BACKUP="$CERTIFICATE_FILE" RELEASE_KEYCHAIN="$work/key/release.keychain-db" "$source/build.sh" --release
[ ! -e "$work/key/release.keychain-db" ] || fail "The keychain with the release certificate is still there."
echo "ok    signed, and the keychain with the certificate is deleted"
"$source/scripts/make-disk-image.sh" "$source/build/release/Proofly.app" "$work/out/Proofly.dmg"

with_password "$source/scripts/make-feed.sh" ${CHANGE_UPDATE_KEY:+"$CHANGE_UPDATE_KEY"} "$work/out" "$ADDRESS/releases/download/$TAG" "$UPDATE_KEY_FILE"
unset PASSWORD
show_typing
[ -n "$DRY_RUN" ] || echo "Both passwords have been used. Eject and remove the drive with the backups now."

SUMS=$(cd "$work/out" && shasum -a 256 Proofly.dmg appcast.xml)
"$source/scripts/check-release-files.sh" "$work/out" "$ADDRESS/releases/download/$TAG"
[ "$(cd "$work/out" && shasum -a 256 Proofly.dmg appcast.xml)" = "$SUMS" ] || fail "The finished files changed while they were checked."
printf '%s\n' "$TAG $COMMIT" "$SUMS" > "$work/out/release.txt"
mv "$work/out" "$FILES"
unchanged_result
KEPT=$'\n'"The finished files are kept in $FILES. When this is solved, go on with ./scripts/release.sh --continue. It needs no password."
with_login

if [ -n "$DRY_RUN" ]; then
    echo "The dry run is finished. The files in $FILES are signed with throwaway keys and cannot be released. Delete the folder."
    exit
fi
confirm_and_upload
