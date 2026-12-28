#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

WALLPAPER_URL="${RAHUL_WALLPAPER_URL:-https://github.com/rahuljangirworks/background}"
WALLPAPER_BRANCH="${RAHUL_WALLPAPER_BRANCH:-main}"
TARGET_DIR="$HOME/Pictures/backgrounds"

# Copies only images that are missing or different; nothing is deleted.
syncWallpapers() {
    rahulSync background "$WALLPAPER_URL" "$WALLPAPER_BRANCH" 1
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    mkdir -p "$TARGET_DIR"
    added=0
    for img in "$RAHUL_REPO_DIR"/*.png "$RAHUL_REPO_DIR"/*.jpg "$RAHUL_REPO_DIR"/*.jpeg; do
        [ -f "$img" ] || continue
        dst="$TARGET_DIR/$(basename "$img")"
        if [ -f "$dst" ] && cmp -s "$img" "$dst"; then
            continue
        fi
        added=$((added + 1))
        rahulRun cp -f "$img" "$dst"
    done
    printf "%b\n" "${GREEN}$added wallpaper(s) copied, $(find "$TARGET_DIR" -maxdepth 1 -type f | wc -l) in $TARGET_DIR${RC}"
}

checkEnv --no-aur
syncWallpapers
