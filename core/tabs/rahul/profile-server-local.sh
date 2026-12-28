#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Calls scripts/dwm-profile of dwm-titus; the profile logic lives there.
applyProfile() {
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] $RAHUL_REPO_DIR/scripts/dwm-profile server-local${RC}"
        return 0
    fi
    bash "$RAHUL_REPO_DIR/scripts/dwm-profile" server-local
}

checkEnv --no-aur
applyProfile
