#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# The lightdm/Makefile of dwm-titus does the install; "install" already
# installs the greeter theme. install-user-avatar adds Rahul's photo.
installLightdmTheme() {
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    if ! command_exists lightdm; then
        printf "%b\n" "${RED}lightdm is not installed${RC}"
        exit 1
    fi
    cd "$RAHUL_REPO_DIR/lightdm"
    if isDryRun; then
        # make -n would still run the recipe lines that call $(MAKE), so only print.
        printf "%b\n" "${YELLOW}[dry-run] $ESCALATION_TOOL make install install-user-avatar USER=$(id -un) (in $RAHUL_REPO_DIR/lightdm)${RC}"
        return 0
    fi
    "$ESCALATION_TOOL" make install install-user-avatar USER="$(id -un)"
}

checkEnv --no-aur
installLightdmTheme
