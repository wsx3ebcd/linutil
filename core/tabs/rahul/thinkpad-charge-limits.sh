#!/bin/sh -e

. ../common-script.sh

# Read-only: charge start and stop thresholds of every battery.
showChargeLimits() {
    found=0
    for bat in /sys/class/power_supply/BAT*; do
        [ -d "$bat" ] || continue
        found=1
        printf "%b\n" "${CYAN}$(basename "$bat")${RC}"
        for field in charge_control_start_threshold charge_control_end_threshold charge_behaviour; do
            if [ -r "$bat/$field" ]; then
                printf "  %-32s %s\n" "$field" "$(cat "$bat/$field")"
            else
                printf "  %-32s %s\n" "$field" "not supported"
            fi
        done
    done
    if [ "$found" = 0 ]; then
        printf "%b\n" "${YELLOW}No battery found${RC}"
    fi
}

showChargeLimits
