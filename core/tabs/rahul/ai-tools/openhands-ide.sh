#!/bin/sh -e

# Desktop launcher for the OpenHands web UI (needs the OpenHands CLI).

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

if ! command_exists openhands; then
    printf "%b\n" "${RED}The 'openhands' CLI is missing. Install 'OpenHands CLI' from this menu first.${RC}"
    exit 1
fi

desktop_dir="$HOME/.local/share/applications"
desktop_file="$desktop_dir/openhands.desktop"
printf "%b\n" "${YELLOW}Writing $desktop_file${RC}"
if isDryRun; then
    printf "%b\n" "${YELLOW}[dry-run] desktop entry not written${RC}"
    exit 0
fi

mkdir -p "$desktop_dir"
printf '%s\n' "[Desktop Entry]" "Type=Application" "Name=OpenHands" \
    "Comment=Open-source AI software engineer" \
    "Exec=sh -c \"$(command -v openhands) serve & sleep 2 && xdg-open http://localhost:3000\"" \
    "Icon=utilities-terminal" "Terminal=true" "Categories=Development;IDE;" \
    "StartupNotify=true" >"$desktop_file"
ideRefreshDesktop
printf "%b\n" "${GREEN}Done. Open 'OpenHands' from the app menu; the UI opens in your browser.${RC}"
