#!/bin/sh
# Tries build.sh and check-build-number.sh in a throwaway repository with its own origin. Never touches the real one.
set -e
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
listener=
trap '[ -z "$listener" ] || { kill $listener; wait $listener || true; } 2>/dev/null; rm -rf "$dir"' EXIT
git init -q --bare "$dir/origin"
git init -q "$dir/work"
mkdir "$dir/work/scripts"
cp build.sh "$dir/work/"
cp scripts/check-build-number.sh scripts/version.sh scripts/new-caches.sh "$dir/work/scripts/"
cd "$dir/work"
git remote add origin "$dir/origin"

release() {  # VERSION and BUILD, either may be empty
    printf 'VERSION=%s\nBUILD=%s\n' "$1" "$2" > version.env
    git add version.env
    git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m "release $1"
    git push -q origin "HEAD:refs/tags/v${3:-$1}"
}
expect() {  # text the output must have, VERSION, BUILD, name of the check, command. "OK: " means that it must succeed.
    printf 'VERSION=%s\nBUILD=%s\n' "$2" "$3" > version.env
    if output=$(${5:-./scripts/check-build-number.sh} 2>&1); then output="OK: $output"; else output="stopped: $output"; fi
    case "$1" in OK:*) wanted="$1*" ;; *) wanted="stopped:*$1*" ;; esac
    case "$output" in $wanted) echo "ok   $4" ;; *) echo "FAIL $4: $output"; exit 1 ;; esac
}

expect "OK: 0.1 (1) is the first release" 0.1 1 "accepts anything valid before the first release"
release 0.9 9
release 0.10 10
expect "OK: 0.11 (11) is higher" 0.11 11 "accepts a higher version and build number"
expect "OK: 1.0 (11) is higher" 1.0 11 "accepts a new main version"
expect "OK: 0.10.1 (11) is higher" 0.10.1 11 "accepts a third part in the version"
expect "Build 10 is not higher than 10" 0.11 10 "refuses the same build number"
expect "Build 9 is not higher than 10" 0.11 9 "refuses a lower build number"
expect "Version 0.10 is not higher than 0.10" 0.10 11 "refuses the same version"
expect "Version 0.9.9 is not higher than 0.10" 0.9.9 11 "refuses a lower version"
expect "Build 9 is not higher than 10" 0.11 9 "a release build stops" "./build.sh --release"
expect "Version 0.10 is not higher" 0.10 11 "refuses a tag of this version" "./scripts/check-build-number.sh $(git rev-parse HEAD~1)"
expect "OK: 0.10 (10) is higher than every release so far, up to 0.9 (9)" 0.10 10 "accepts it on the commit that is given" "./scripts/check-build-number.sh $(git rev-parse HEAD)"
for bad in "" 0 04 1.2 4a -1 '"4"' '$(id)' 9999999999; do
    expect "BUILD in version.env must" 0.11 "$bad" "refuses the build number \"$bad\""
    expect "BUILD in version.env must" 0.11 "$bad" "an ordinary build refuses it too" ./build.sh
done
for bad in "" 1 1. .1 1..2 1.2.3.4 1.2b '1.2</string>'; do
    expect "VERSION in version.env must" "$bad" 11 "refuses the version \"$bad\""
    expect "VERSION in version.env must" "$bad" 11 "an ordinary build refuses it too" ./build.sh
done

# Every release known here is valid and lower, so only origin can be the reason.
git remote set-url origin "$dir/missing"
expect "Could not get the releases from origin" 0.11 11 "refuses if origin cannot be reached"
/usr/bin/perl -MIO::Socket::INET -e '$| = 1; my $s = IO::Socket::INET->new(Listen => 5, LocalAddr => "127.0.0.1"); print $s->sockport, "\n";
    my @open; while (my $c = $s->accept) { push @open, $c }' > "$dir/port" &
listener=$!
while [ ! -s "$dir/port" ]; do sleep 0.1; done
git remote set-url origin "git://127.0.0.1:$(cat "$dir/port")/proofly"
FETCH_SECONDS=2 expect "Origin did not answer in time" 0.11 11 "gives up if origin never answers"

git remote set-url origin "$dir/origin"
release 0.11 ""
expect "Release v0.11 has no valid BUILD" 0.12 12 "refuses if a release has no build number"
release "" 11 0.11.1
git push -q origin :refs/tags/v0.11
expect "Release v0.11.1 has no valid VERSION" 0.12 12 "refuses if a release has no version"
