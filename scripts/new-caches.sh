# Read by build.sh and other scripts. Lets swift and clang start with empty caches and without the user's settings, such as mirrors of packages.
#
#   use_new_caches <new folder>    `swift` in the script then uses only this folder. Its path must be a full one.
#   remove_with_caches <folder>    deletes the folder that has them
#
# A script that was started by another one uses the folder of that one, because filling the caches takes about 20 seconds.
use_new_caches() {
    NEW_CACHES=${NEW_CACHES:-$1}
    mkdir -p "$NEW_CACHES/modules"
    # xcrun remembers where the tools are.
    export NEW_CACHES CLANG_MODULE_CACHE_PATH="$NEW_CACHES/modules" xcrun_db="$NEW_CACHES/xcrun_db"
}
remove_with_caches() {
    local folder place tries
    for tries in 1 2 3 4 5; do
        [ -d "$1" ] || return 0
        # Xcode can open a disk image with its Metal tools in there, even after the build. Nothing can delete an open one.
        folder=$(cd "$1" && pwd -P) || return 1
        /sbin/mount | sed -n 's/^[^ ]* on \(.*\) ([^(]*)$/\1/p' | while read -r place; do
            case $place in "$folder"/*) /usr/bin/hdiutil detach -quiet -force "$place" < /dev/null 2>/dev/null || true ;; esac
        done
        rm -rf "$1" 2>/dev/null && return 0
        sleep 1
    done
    rm -rf "$1"
}
swift() { HOME="${NEW_CACHES:-$HOME}" CFFIXED_USER_HOME="${NEW_CACHES:-$HOME}" command swift "$@"; }
