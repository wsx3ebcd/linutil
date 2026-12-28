#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Wi-Fi power save off for this boot. RAHUL_DRY_RUN=1 only shows the state.
wifiPowerSaveOff() {
    if ! command_exists iw; then
        printf "%b\n" "${RED}iw is not installed${RC}"
        exit 1
    fi
    found=0
    for dev in $(iw dev | awk '$1 == "Interface" {print $2}'); do
        found=1
        state=$(iw dev "$dev" get power_save)
        printf "%b\n" "${CYAN}$dev: $state${RC}"
        case "$state" in
            *off*) printf "%b\n" "${GREEN}$dev power save is already off${RC}" ;;
            *) rahulRun "$ESCALATION_TOOL" iw dev "$dev" set power_save off ;;
        esac
    done
    if [ "$found" = 0 ]; then
        printf "%b\n" "${YELLOW}No Wi-Fi interface found${RC}"
    fi
}

checkEnv --no-aur
wifiPowerSaveOff
