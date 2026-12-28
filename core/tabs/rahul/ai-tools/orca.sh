#!/bin/sh -e

# Orca ADE from the latest GitHub release: rpm or deb through the package
# manager, the AUR package on Arch, an AppImage everywhere else.
# Pass --force to skip the "already installed" question.

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

REPO="stablyai/orca"
APPIMAGE="$HOME/.local/share/orca/Orca.AppImage"
BIN_DIR="$HOME/.local/bin"
ICON_DIR="$HOME/.local/share/icons/hicolor/512x512/apps"
ICON_URL="https://www.onorca.dev/icon.png"

findExec() {
    for exe in /opt/Orca/orca-ide "$APPIMAGE"; do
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
        printf "%b\n" "${RED}Orca executable not found after install${RC}"
        exit 1
    }
    mkdir -p "$BIN_DIR" "$ICON_DIR" "$HOME/.local/share/applications"
    ln -sf "$exe" "$BIN_DIR/orca-ide"

    # 'orca' is also the GNOME screen reader, so only take the name when free.
    if ! command_exists orca || [ "$(command -v orca)" = "$BIN_DIR/orca" ]; then
        ln -sf "$exe" "$BIN_DIR/orca"
    else
        printf "%b\n" "${CYAN}'orca' is the system screen reader; start Orca ADE with 'orca-ide'${RC}"
    fi

    icon="$ICON_DIR/orca-ide.png"
    if [ ! -f "$icon" ]; then
        if [ -f /usr/share/icons/hicolor/512x512/apps/orca-ide.png ]; then
            cp /usr/share/icons/hicolor/512x512/apps/orca-ide.png "$icon"
        else
            curl -fsSL "$ICON_URL" -o "$icon" 2>/dev/null || rm -f "$icon"
        fi
    fi

    printf '%s\n' "[Desktop Entry]" "Name=Orca" "GenericName=Agent Development Environment" \
        "Comment=Agent Development Environment for parallel AI coding agents" \
        "Exec=$exe %U" "Terminal=false" "Type=Application" "Icon=orca-ide" "StartupWMClass=orca" \
        "MimeType=text/markdown;text/csv;text/tab-separated-values;x-scheme-handler/orca;" \
        "Categories=Development;IDE;" >"$HOME/.local/share/applications/orca-ide.desktop"
    ideRefreshDesktop
}

force=0
for arg in "$@"; do
    case "$arg" in
        --force | -f | --update | -u | -y | --yes) force=1 ;;
    esac
done

if [ "$force" -eq 0 ] && { command_exists orca-ide || [ -x /opt/Orca/orca-ide ] || [ -x "$APPIMAGE" ]; }; then
    printf "%b\n" "${GREEN}Orca ADE is already installed${RC}"
    if ! ideYesNo "Reinstall or update it?" n; then
        setupIntegrations
        printf "%b\n" "${GREEN}Launcher and desktop entry refreshed${RC}"
        exit 0
    fi
fi

if [ "$ARCH" = aarch64 ]; then
    ideInstallGithubApp "Orca ADE" "$REPO" 'orca-ide-.*\.aarch64\.rpm$' 'orca-ide_.*_arm64\.deb$' \
        'orca-linux-arm64\.AppImage$' "$APPIMAGE" orca-ide-bin
else
    ideInstallGithubApp "Orca ADE" "$REPO" 'orca-ide-.*\.x86_64\.rpm$' 'orca-ide_.*_amd64\.deb$' \
        'orca-linux\.AppImage$' "$APPIMAGE" orca-ide-bin
fi

setupIntegrations
printf "%b\n" "${GREEN}Orca ADE is ready (installed as $IDE_VIA). Start it from the app menu or run 'orca-ide'.${RC}"
