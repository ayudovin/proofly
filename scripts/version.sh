# Sets VERSION and BUILD from version.env, and stops if one is malformed. Read by other scripts from the main folder.
value_of() { sed -n "s/^$1=//p"; }
is_build() { case "$1" in ''|0*|*[!0-9]*|??????????*) return 1 ;; esac; }
is_version() { case "$1" in *[!0-9.]*|.*|*.|*..*|*.*.*.*) return 1 ;; *.*) ;; *) return 1 ;; esac; }

VERSION=$(value_of VERSION < version.env)
BUILD=$(value_of BUILD < version.env)
is_version "$VERSION" || { echo "VERSION in version.env must look like 1.2 or 1.2.3, not \"$VERSION\"." >&2; exit 1; }
is_build "$BUILD" || { echo "BUILD in version.env must be a whole number above 0, not \"$BUILD\"." >&2; exit 1; }
