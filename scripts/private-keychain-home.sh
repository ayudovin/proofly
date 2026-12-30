# Read by build.sh and other scripts. Gives single `security` and `codesign` calls a home folder of their own, so that they
# use a keychain search list with one keychain file and cannot reach the real list or the default keychain.
# Needed because codesign on older macOS finds a certificate only in a listed keychain, even with --keychain.
#
#   make_private_home <keychain file>   sets PRIVATE_HOME. The file does not have to exist yet.
#   HOME="$PRIVATE_HOME" codesign …     only for the calls that need it
#   remove_private_home                 in a trap for EXIT. Fails if the real settings changed meanwhile.

PRIVATE_HOME=
real_keychain_settings() {
    { security default-keychain; security login-keychain; security list-keychains -d user; security list-keychains; } 2>&1 || true
}

make_private_home() {
    REAL_KEYCHAIN_SETTINGS=$(real_keychain_settings)
    # macOS lists the real path, without links such as /tmp.
    keychain=$(cd -P "$(dirname "$1")" && pwd -P)/$(basename "$1") || return 1
    PRIVATE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/proofly-home.XXXXXX") || return 1  # only this user can open it
    mkdir -p "$PRIVATE_HOME/Library/Preferences" "$PRIVATE_HOME/Library/Keychains"
    # Written as a file, not with `security list-keychains -s`: if some macOS ignores HOME, that would change the real list.
    list=$PRIVATE_HOME/Library/Preferences/com.apple.security.plist
    plutil -create xml1 "$list"
    plutil -insert DLDBSearchList -array "$list"
    plutil -insert DLDBSearchList.0 -dictionary "$list"
    plutil -insert DLDBSearchList.0.DbName -string "$keychain" "$list"
    plutil -insert DLDBSearchList.0.GUID -string "{87191ca3-0fc9-11d4-849a-000502b52122}" "$list"  # gGuidAppleCSPDL: keychain files
    plutil -insert DLDBSearchList.0.SubserviceId -integer 0 "$list"
    plutil -insert DLDBSearchList.0.SubserviceType -integer 6 "$list"
    # Only reads. Proves that macOS uses the private home before anything else relies on it.
    if [ "$(HOME="$PRIVATE_HOME" security list-keychains -d user 2>&1)" != "    \"$keychain\"" ]; then
        echo "macOS does not use the private keychain list, so this stops before it could touch the real one." >&2
        return 1
    fi
}

remove_private_home() {
    [ -n "$PRIVATE_HOME" ] || return 0
    rm -rf "$PRIVATE_HOME"
    PRIVATE_HOME=
    if [ "$(real_keychain_settings)" != "$REAL_KEYCHAIN_SETTINGS" ]; then
        echo "The default keychain or the keychain search list of this Mac changed while this ran. Nothing was repaired. Before:" >&2
        echo "$REAL_KEYCHAIN_SETTINGS" >&2
        return 1
    fi
}
