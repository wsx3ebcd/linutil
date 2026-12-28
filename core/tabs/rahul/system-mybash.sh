#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# starship-theme replaces ~/.config/starship.toml with a themed copy, and
# setup.sh links it back to the plain file. Find the palette in use so it can
# be applied again afterwards. Prints nothing for a link or an unknown file.
activePalette() {
    cfg="$HOME/.config/starship.toml"
    theme="$RAHUL_REPO_DIR/starship-theme"
    if [ -L "$cfg" ] || [ ! -f "$cfg" ] || [ ! -f "$theme" ]; then
        return 0
    fi
    probe=$(mktemp)
    for name in $(bash "$theme" list | sed -n 's/^  //p'); do
        STARSHIP_CONFIG="$probe" bash "$theme" "$name" >/dev/null 2>&1 || continue
        if cmp -s "$probe" "$cfg"; then
            printf "%s\n" "$name"
            break
        fi
    done
    rm -f "$probe"
}

installMybash() {
    rahulSync mybash
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    cd "$RAHUL_REPO_DIR"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] sh setup.sh (in $RAHUL_REPO_DIR)${RC}"
        return 0
    fi
    palette=$(activePalette)
    sh setup.sh
    if [ -n "$palette" ]; then
        printf "%b\n" "${CYAN}Applying the $palette starship palette again${RC}"
        bash "$RAHUL_REPO_DIR/starship-theme" "$palette"
    fi
}

checkEnv --no-aur
installMybash
