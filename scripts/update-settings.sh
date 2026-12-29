# Sets UPDATE_PUBLIC_KEY and UPDATE_FEED from update.env, and stops if one is missing or malformed. Never shows a refused key.
# Read by other scripts from the main folder, after version.sh.
given_key=${UPDATE_PUBLIC_KEY-}
UPDATE_PUBLIC_KEY=$(value_of UPDATE_PUBLIC_KEY < update.env)
UPDATE_FEED=$(value_of UPDATE_FEED < update.env)
[ -n "$UPDATE_PUBLIC_KEY" ] || { echo "A release needs the public update key in update.env, see docs/releasing.md." >&2; exit 1; }
[ -z "$given_key" ] || [ "$given_key" = "$UPDATE_PUBLIC_KEY" ] || { echo "UPDATE_PUBLIC_KEY is not the key in update.env. Only that one can be used." >&2; exit 1; }
case "$UPDATE_PUBLIC_KEY" in *[!A-Za-z0-9+/=]*) key_bytes=0 ;; *) key_bytes=$(printf '%s' "$UPDATE_PUBLIC_KEY" | base64 -D 2>/dev/null | wc -c | tr -d ' ') ;; esac
[ "$key_bytes" = 32 ] || { echo "UPDATE_PUBLIC_KEY in update.env is not a public update key." >&2; exit 1; }
case "$UPDATE_FEED" in *[!A-Za-z0-9:/._-]*) UPDATE_FEED= ;; https://?*) ;; *) UPDATE_FEED= ;; esac
[ -n "$UPDATE_FEED" ] || { echo "UPDATE_FEED in update.env is not an https address." >&2; exit 1; }
