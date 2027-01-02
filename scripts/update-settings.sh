# Sets UPDATE_PUBLIC_KEY and UPDATE_FEED from update.env, and stops if one is missing or malformed. Never shows a refused key.
# FEED_KEY is the public key that the feed must be signed with. It is the same one, except in the one release that changes the key: then
# UPDATE_KEY_CHANGE is set, and the feed is signed with the old key, because installed copies accept no other.
# Read by other scripts from the main folder, after version.sh.
given_key=${UPDATE_PUBLIC_KEY-}
UPDATE_PUBLIC_KEY=$(value_of UPDATE_PUBLIC_KEY < update.env)
UPDATE_KEY_CHANGE=$(value_of UPDATE_KEY_CHANGE_FROM < update.env)
UPDATE_FEED=$(value_of UPDATE_FEED < update.env)
is_update_key() { case "$1" in *[!A-Za-z0-9+/=]*) return 1 ;; *) [ "$(printf '%s' "$1" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" = 32 ] ;; esac; }
[ -n "$UPDATE_PUBLIC_KEY" ] || { echo "A release needs the public update key in update.env, see docs/releasing.md." >&2; exit 1; }
[ -z "$given_key" ] || [ "$given_key" = "$UPDATE_PUBLIC_KEY" ] || { echo "UPDATE_PUBLIC_KEY is not the key in update.env. Only that one can be used." >&2; exit 1; }
is_update_key "$UPDATE_PUBLIC_KEY" || { echo "UPDATE_PUBLIC_KEY in update.env is not a public update key." >&2; exit 1; }
case "$UPDATE_KEY_CHANGE" in
    ""|lost) FEED_KEY=$UPDATE_PUBLIC_KEY ;;  # a lost key cannot sign, so installed copies will not get this release
    *)
        FEED_KEY=$UPDATE_KEY_CHANGE
        is_update_key "$FEED_KEY" && [ "$FEED_KEY" != "$UPDATE_PUBLIC_KEY" ] ||
            { echo "UPDATE_KEY_CHANGE_FROM in update.env must be empty, the word lost, or another public update key than UPDATE_PUBLIC_KEY." >&2; exit 1; } ;;
esac
case "$UPDATE_FEED" in *[!A-Za-z0-9:/._-]*) UPDATE_FEED= ;; https://?*) ;; *) UPDATE_FEED= ;; esac
[ -n "$UPDATE_FEED" ] || { echo "UPDATE_FEED in update.env is not an https address." >&2; exit 1; }
