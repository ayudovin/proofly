#!/bin/sh
# Tries build.sh --release and check-build-number.sh in a throwaway repository with its own origin. Never touches the real one.
set -e
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
git init -q --bare "$dir/origin"
git init -q "$dir/work"
mkdir "$dir/work/scripts"
cp build.sh "$dir/work/"
cp scripts/check-build-number.sh "$dir/work/scripts/"
cd "$dir/work"
git remote add origin "$dir/origin"

release() {  # tag, content of version.env
    echo "$2" > version.env
    git add version.env
    git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m "$1"
    git push -q origin "HEAD:refs/tags/$1"
}
expect() {  # yes or no, BUILD, name of the check
    printf 'VERSION=9.9\nBUILD=%s\n' "$2" > version.env
    if output=$(./scripts/check-build-number.sh 2>&1); then result=yes; else result=no; fi
    [ "$result" = "$1" ] || { echo "FAIL $3: $output"; exit 1; }
    echo "ok   $3: $output"
}

expect yes 1 "accepts any number before the first release"
expect no "" "refuses a missing number"
expect no 1.2 "refuses a number that is not whole"
release v0.9 BUILD=9
release v0.10 BUILD=10
expect yes 11 "accepts a higher number"
expect no 10 "refuses the same number"
expect no 9 "refuses a lower number"
if output=$(./build.sh --release 2>&1); then echo "FAIL a release build goes on"; exit 1; fi
case "$output" in *"not higher than 10"*) echo "ok   a release build stops: $output" ;; *) echo "FAIL $output"; exit 1 ;; esac
release v0.11 VERSION=0.11
expect no 12 "refuses if a release has no number"
git remote set-url origin "$dir/missing"
expect no 12 "refuses if origin cannot be reached"
