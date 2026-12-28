#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

RULE_FILE="/etc/udev/rules.d/90-backlight.rules"

# Members of the video group may write the brightness file.
installBacklightRule() {
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    cat >"$tmp" <<'RULE'
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
RULE
    rahulInstallFile "$tmp" "$RULE_FILE" 644
    if [ "$RAHUL_CHANGED" = 1 ]; then
        rahulRun "$ESCALATION_TOOL" udevadm control --reload
        rahulRun "$ESCALATION_TOOL" udevadm trigger --subsystem-match=backlight --action=add
    fi
}

checkEnv --no-aur
installBacklightRule
