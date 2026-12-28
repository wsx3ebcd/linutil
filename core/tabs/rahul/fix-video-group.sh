#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

addToVideoGroup() {
    user=$(id -un)
    if id -nG "$user" | tr ' ' '\n' | grep -qx video; then
        printf "%b\n" "${GREEN}$user is already in the video group${RC}"
        return 0
    fi
    printf "%b\n" "${YELLOW}Adding $user to the video group${RC}"
    rahulRun "$ESCALATION_TOOL" usermod -aG video "$user"
    printf "%b\n" "${CYAN}Log out and back in for the group to apply${RC}"
}

checkEnv --no-aur
addToVideoGroup
