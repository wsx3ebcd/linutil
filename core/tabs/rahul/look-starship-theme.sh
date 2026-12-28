#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# RAHUL_STARSHIP_THEME=<name> applies a theme directly (for example
# jharokha); without it the mybash picker opens.
pickStarshipTheme() {
    rahulSync mybash
    script="$RAHUL_REPO_DIR/starship-theme"
    if isDryRun && [ ! -f "$script" ]; then
        return 0
    fi
    if [ ! -f "$script" ]; then
        printf "%b\n" "${RED}$script not found${RC}"
        exit 1
    fi
    if [ -n "${RAHUL_STARSHIP_THEME:-}" ]; then
        rahulRun bash "$script" "$RAHUL_STARSHIP_THEME"
    elif isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] would open the theme picker${RC}"
    else
        bash "$script"
    fi
}

checkEnv --no-aur
pickStarshipTheme
