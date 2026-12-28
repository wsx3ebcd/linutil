#!/bin/sh -e

# Traycer desktop app from the latest GitHub release: rpm or deb through the
# package manager, the AUR package on Arch, an AppImage everywhere else.
# Pass --force to skip the "already installed" question.

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

REPO="traycerai/traycer"
APPIMAGE="$HOME/.local/share/traycer/Traycer.AppImage"
BIN_DIR="$HOME/.local/bin"
ICON_DIR="$HOME/.local/share/icons/hicolor/512x512/apps"
ICON_URL="https://raw.githubusercontent.com/traycerai/traycer/main/clients/desktop/resources/bundle/icon.png"

# The executable the desktop entry and the launcher link point to.
findExec() {
    for exe in /opt/Traycer/traycer-desktop "$APPIMAGE"; do
        if [ -x "$exe" ]; then
            printf '%s\n' "$exe"
            return 0
        fi
    done
    return 1
}

setupIntegrations() {
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] link launchers, fetch icon, write desktop entry${RC}"
        return 0
    fi
    exe="$(findExec)" || {
        printf "%b\n" "${RED}Traycer executable not found after install${RC}"
        exit 1
    }
    mkdir -p "$BIN_DIR" "$ICON_DIR" "$HOME/.local/share/applications"
    ln -sf "$exe" "$BIN_DIR/traycer-desktop"

    # 'traycer' is the CLI from npm when present, otherwise the desktop app.
    if ! command_exists traycer; then
        ln -sf "$exe" "$BIN_DIR/traycer"
    fi

    icon="$ICON_DIR/traycer-desktop.png"
    if [ ! -f "$icon" ]; then
        if [ -f /usr/share/icons/hicolor/512x512/apps/traycer-desktop.png ]; then
            cp /usr/share/icons/hicolor/512x512/apps/traycer-desktop.png "$icon"
        else
            curl -fsSL "$ICON_URL" -o "$icon" 2>/dev/null || rm -f "$icon"
        fi
    fi

    printf '%s\n' "[Desktop Entry]" "Name=Traycer" "GenericName=Agent Development Environment" \
        "Comment=Agent orchestration for parallel AI coding agents across git worktrees" \
        "Exec=$exe %U" "Terminal=false" "Type=Application" "Icon=traycer-desktop" \
        "StartupWMClass=traycer" "MimeType=x-scheme-handler/traycer;" \
        "Categories=Development;IDE;" "StartupNotify=true" \
        >"$HOME/.local/share/applications/traycer-desktop.desktop"
    ideRefreshDesktop
}

force=0
for arg in "$@"; do
    case "$arg" in
        --force | -f | --update | -u | -y | --yes) force=1 ;;
    esac
done

if [ "$force" -eq 0 ] && { command_exists traycer-desktop || [ -x /opt/Traycer/traycer-desktop ] || [ -x "$APPIMAGE" ]; }; then
    printf "%b\n" "${GREEN}Traycer is already installed${RC}"
    if ! ideYesNo "Reinstall or update it?" n; then
        setupIntegrations
        printf "%b\n" "${GREEN}Launcher and desktop entry refreshed${RC}"
        exit 0
    fi
fi

if [ "$ARCH" = aarch64 ]; then
    ideInstallGithubApp Traycer "$REPO" 'traycer-desktop-.*[-.]aarch64\.rpm$' 'traycer-desktop-.*[-.]arm64\.deb$' \
        'traycer-desktop-.*[-.]arm64\.AppImage$' "$APPIMAGE" traycer-desktop-bin
else
    ideInstallGithubApp Traycer "$REPO" 'traycer-desktop-.*[-.]x86_64\.rpm$' 'traycer-desktop-.*[-.]amd64\.deb$' \
        'traycer-desktop-.*[-.]x86_64\.AppImage$' "$APPIMAGE" traycer-desktop-bin
fi

setupIntegrations
printf "%b\n" "${GREEN}Traycer is ready (installed as $IDE_VIA). Start it from the app menu or run 'traycer-desktop'.${RC}"
