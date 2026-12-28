#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Fresh machine: the repo's own install.sh. Installed machine: its
# dev-sync-install.sh, which skips work when everything already matches.
installDwmTitus() {
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    cd "$RAHUL_REPO_DIR"
    if command_exists dwm; then
        if isDryRun; then
            printf "%b\n" "${CYAN}dwm is installed, running dev-sync-install.sh --check${RC}"
            sh scripts/dev-sync-install.sh --check || printf "%b\n" "${YELLOW}The live install differs from the checkout (see above)${RC}"
        else
            sh scripts/dev-sync-install.sh
        fi
    elif isDryRun; then
        ./install.sh --dry-run --non-interactive
    else
        ./install.sh --non-interactive --yes
    fi
}

checkEnv --no-aur
installDwmTitus
