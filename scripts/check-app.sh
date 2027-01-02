# Read by make-disk-image.sh, make-feed.sh and check-release-files.sh from the main folder, after version.sh and update-settings.sh.
# Sets RELEASE_CERTIFICATE from release-certificate.env, and stops if there is none.
#
#   setting <app> <name>              prints a value from its Info.plist, or nothing
#   check_app <app> [<test feed>]     stops unless it is Proofly with the release certificate, the version in version.env and the update
#                                     settings in update.env. With an address, accepts only a test build for that address.
RELEASE_CERTIFICATE=$(value_of CERTIFICATE_SHA1 < release-certificate.env)
case "$RELEASE_CERTIFICATE" in *[!0-9A-F]*) RELEASE_CERTIFICATE= ;; ????????????????????????????????????????) ;; *) RELEASE_CERTIFICATE= ;; esac
[ -n "$RELEASE_CERTIFICATE" ] || { echo "release-certificate.env does not name the release certificate yet, see docs/releasing.md." >&2; exit 1; }
RELEASE_REQUIREMENT="identifier \"io.github.ayudovin.proofly\" and certificate leaf = H\"$RELEASE_CERTIFICATE\""

# On macOS 15, plutil writes its error to standard output.
setting() { if value=$(plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null); then printf '%s' "$value"; fi; }

check_app() {
    [ -d "$1" ] && [ ! -L "$1" ] || { echo "$1 is not an app, or only a link to one." >&2; exit 1; }
    codesign --verify --deep --strict -R="$RELEASE_REQUIREMENT" "$1" &&
        [ "$(setting "$1" CFBundleIdentifier)" = io.github.ayudovin.proofly ] || { echo "The app is not signed as Proofly with the release certificate, or was changed." >&2; exit 1; }
    [ "$(setting "$1" SUPublicEDKey)" = "$UPDATE_PUBLIC_KEY" ] || { echo "The app has another public update key than update.env." >&2; exit 1; }
    if [ -n "$2" ]; then
        [ "$(setting "$1" ProoflyTestBuild) $(setting "$1" SUFeedURL)" = "true $2" ] || { echo "The app is not a test build for $2." >&2; exit 1; }
    else
        [ -z "$(setting "$1" ProoflyTestBuild)" ] || { echo "The app is a test build. It must not be published." >&2; exit 1; }
        [ "$(setting "$1" SUFeedURL)" = "$UPDATE_FEED" ] || { echo "The app looks for updates at another address than $UPDATE_FEED." >&2; exit 1; }
    fi
    [ "$(setting "$1" CFBundleShortVersionString) $(setting "$1" CFBundleVersion)" = "$VERSION $BUILD" ] ||
        { echo "The app is version $(setting "$1" CFBundleShortVersionString) ($(setting "$1" CFBundleVersion)), but version.env has $VERSION ($BUILD)." >&2; exit 1; }
}
