# Read by build.sh and other scripts. Lets swift and clang start with empty caches and without the user's settings, such as mirrors of packages.
#
#   use_new_caches <new folder>    `swift` in the script then uses only this folder. Its path must be a full one.
#
# A script that was started by another one uses the folder of that one, because filling the caches takes about 20 seconds.
use_new_caches() {
    NEW_CACHES=${NEW_CACHES:-$1}
    mkdir -p "$NEW_CACHES/modules"
    # xcrun remembers where the tools are.
    export NEW_CACHES CLANG_MODULE_CACHE_PATH="$NEW_CACHES/modules" xcrun_db="$NEW_CACHES/xcrun_db"
}
swift() { HOME="${NEW_CACHES:-$HOME}" CFFIXED_USER_HOME="${NEW_CACHES:-$HOME}" command swift "$@"; }
