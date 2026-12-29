#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Calls scripts/dwm-profile of dwm-titus; the profile logic lives there.
applyProfile() {
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] $RAHUL_REPO_DIR/scripts/dwm-profile laptop${RC}"
        return 0
    fi
    bash "$RAHUL_REPO_DIR/scripts/dwm-profile" laptop
    # Display profile from the panel's own mode, DPI and cursor size, kept at login.
    # Needs a running X session; without one the profile is left for the next login.
    if [ -n "${DISPLAY:-}" ]; then
        bash "$RAHUL_REPO_DIR/scripts/dwm-display-profile" init laptop
    else
        printf "%b\n" "${YELLOW}No DISPLAY: display profile skipped${RC}"
    fi
}

checkEnv --no-aur
applyProfile
