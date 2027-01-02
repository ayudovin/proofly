#!/bin/sh
# Stops if VERSION or BUILD in version.env is not higher than in every release. Updates rely on BUILD always increasing.
# Releases are the tags v* on origin, and each has its own version.env. Run this before tagging the new one.
# With a commit as argument, the tag of this version may already be there, if it is on that commit: an upload was interrupted.
set -e
cd "$(dirname "$0")/.."
. ./scripts/version.sh

# Ask origin, because local tags can be missing or old. Kept apart from them under refs/releases.
# Git has no time limit of its own. Job control (set -m) makes its helper programs stop with it.
set -m
GIT_TERMINAL_PROMPT=0 git fetch --quiet --no-tags --prune origin '+refs/tags/v*:refs/releases/v*' </dev/null &
set +m
fetch=$!
tries=$((${FETCH_SECONDS:-60} * 5))
while kill -0 $fetch 2>/dev/null; do
    if [ $tries -le 0 ]; then
        kill -- -$fetch 2>/dev/null || true
        echo "Origin did not answer in time, so the releases are not known." >&2
        exit 1
    fi
    tries=$((tries - 1))
    sleep 0.2
done
wait $fetch || { echo "Could not get the releases from origin." >&2; exit 1; }

is_above() {  # compares versions number by number, so 0.10 is above 0.9
    awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
        for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0)
        exit 1 }'
}
last=0
last_version=0.0
for ref in $(git for-each-ref --format='%(refname)' refs/releases); do
    name=${ref#refs/releases/}
    [ -z "$1" ] || [ "$name $(git rev-parse "$ref^{commit}")" != "v$VERSION $1" ] || continue
    number=$(git show "$ref:version.env" | value_of BUILD)
    version=$(git show "$ref:version.env" | value_of VERSION)
    is_build "$number" || { echo "Release $name has no valid BUILD in version.env." >&2; exit 1; }
    is_version "$version" || { echo "Release $name has no valid VERSION in version.env." >&2; exit 1; }
    if [ "$number" -gt "$last" ]; then last=$number; last_name=$name; fi
    if is_above "$version" "$last_version"; then last_version=$version; last_version_name=$name; fi
done

if [ "$last" = 0 ]; then echo "$VERSION ($BUILD) is the first release."; exit; fi
[ "$BUILD" -gt "$last" ] || { echo "Build $BUILD is not higher than $last, the build number of release $last_name. Raise BUILD in version.env." >&2; exit 1; }
is_above "$VERSION" "$last_version" || { echo "Version $VERSION is not higher than $last_version, the version of release $last_version_name. Raise VERSION in version.env." >&2; exit 1; }
echo "$VERSION ($BUILD) is higher than every release so far, up to $last_version ($last)."
