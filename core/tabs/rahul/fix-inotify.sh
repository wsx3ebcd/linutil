#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

CONF_FILE="/etc/sysctl.d/90-inotify.conf"

setInotifyLimit() {
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    printf '%s\n' "fs.inotify.max_user_instances = 512" >"$tmp"
    rahulInstallFile "$tmp" "$CONF_FILE" 644
    current=$(sysctl -n fs.inotify.max_user_instances)
    if [ "$current" -lt 512 ]; then
        rahulRun "$ESCALATION_TOOL" sysctl -w fs.inotify.max_user_instances=512
    else
        printf "%b\n" "${GREEN}fs.inotify.max_user_instances is $current${RC}"
    fi
}

checkEnv --no-aur
setInotifyLimit
