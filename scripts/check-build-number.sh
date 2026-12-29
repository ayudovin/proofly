#!/bin/sh
# Stops if BUILD in version.env is not higher than in every release. Updates rely on it always increasing.
# Releases are the tags v* on origin, and each has its own version.env. Run this before tagging the new one.
set -e
cd "$(dirname "$0")/.."

build_in() { sed -n 's/^BUILD=//p'; }
is_number() { case "$1" in ''|0*|*[!0-9]*) return 1 ;; esac; }

BUILD=$(build_in < version.env)
is_number "$BUILD" || { echo "BUILD in version.env must be a whole number above 0, not \"$BUILD\"." >&2; exit 1; }

# Ask origin, because local tags can be missing or old. Kept apart from them under refs/releases.
git fetch --quiet --no-tags --prune origin '+refs/tags/v*:refs/releases/v*' || { echo "Could not get the releases from origin." >&2; exit 1; }

last=0
for ref in $(git for-each-ref --format='%(refname)' refs/releases); do
    number=$(git show "$ref:version.env" | build_in)
    is_number "$number" || { echo "Release ${ref#refs/releases/} has no valid BUILD in version.env." >&2; exit 1; }
    if [ "$number" -gt "$last" ]; then last=$number; name=${ref#refs/releases/}; fi
done

if [ "$last" = 0 ]; then echo "Build $BUILD is the first release."; exit; fi
[ "$BUILD" -gt "$last" ] || { echo "Build $BUILD is not higher than $last, the build number of release $name. Raise BUILD in version.env." >&2; exit 1; }
echo "Build $BUILD is higher than $last, the build number of release $name."
