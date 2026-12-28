#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

TARGET_DIR="$HOME/.config/quickshell/assets"

# R logo and the other quickshell assets of dwm-titus. Only files that
# differ are copied; Quickshell reloads on file change.
syncAssets() {
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    src="$RAHUL_REPO_DIR/config/quickshell/assets"
    if [ ! -d "$src" ]; then
        printf "%b\n" "${RED}$src not found${RC}"
        exit 1
    fi
    (cd "$src" && find . -type f) | while IFS= read -r rel; do
        if [ -f "$TARGET_DIR/$rel" ] && cmp -s "$src/$rel" "$TARGET_DIR/$rel"; then
            continue
        fi
        printf "%b\n" "${YELLOW}Updating $rel${RC}"
        rahulRun mkdir -p "$(dirname "$TARGET_DIR/$rel")"
        rahulRun cp -f "$src/$rel" "$TARGET_DIR/$rel"
    done
    printf "%b\n" "${GREEN}Quickshell assets are in sync with $RAHUL_REPO_DIR${RC}"
}

checkEnv --no-aur
syncAssets
