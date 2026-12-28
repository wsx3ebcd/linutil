#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

RULE_FILE="/etc/polkit-1/rules.d/50-dwm-titus-power.rules"

# Local wheel users may power off, reboot and suspend from the panel.
installPolkitRule() {
    rahulSync dwm-titus
    src="$RAHUL_REPO_DIR/config/polkit/50-dwm-titus-power.rules"
    if [ ! -f "$src" ]; then
        if isDryRun; then
            printf "%b\n" "${YELLOW}[dry-run] would install $src to $RULE_FILE${RC}"
            return 0
        fi
        printf "%b\n" "${RED}$src not found${RC}"
        exit 1
    fi
    rahulInstallFile "$src" "$RULE_FILE" 644
}

checkEnv --no-aur
installPolkitRule
