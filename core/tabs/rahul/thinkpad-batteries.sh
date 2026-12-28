#!/bin/sh -e

. ../common-script.sh

# Read-only: state of every battery.
showBatteries() {
    found=0
    for bat in /sys/class/power_supply/BAT*; do
        [ -d "$bat" ] || continue
        found=1
        printf "%b\n" "${CYAN}$(basename "$bat")${RC}"
        for field in status capacity cycle_count energy_full energy_full_design; do
            [ -r "$bat/$field" ] && printf "  %-20s %s\n" "$field" "$(cat "$bat/$field")"
        done
    done
    if [ "$found" = 0 ]; then
        printf "%b\n" "${YELLOW}No battery found${RC}"
    fi
}

showBatteries
