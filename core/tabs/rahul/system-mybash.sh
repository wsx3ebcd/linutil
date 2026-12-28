#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

installMybash() {
    rahulSync mybash
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    cd "$RAHUL_REPO_DIR"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] sh setup.sh (in $RAHUL_REPO_DIR)${RC}"
        return 0
    fi
    sh setup.sh
}

checkEnv --no-aur
installMybash
