# Read by the scripts that make or open a disk image.
#
#   patiently <command>    Runs it again for up to half a minute if macOS is busy, for example with other disk images.
#                          Shows what the command says only if it fails.
patiently() {
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if patient_output=$("$@" < /dev/null 2>&1); then return 0; fi
        case "$patient_output" in *"Resource busy"*|*"Resource temporarily unavailable"*) sleep 3 ;; *) break ;; esac
    done
    printf '%s\n' "$patient_output" >&2
    return 1
}
