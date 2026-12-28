#!/bin/sh -e

# Kiro IDE from the universal Linux tar.gz downloaded from https://kiro.dev.
# Archive: first argument, $KIRO_IDE_TARBALL, or asked (the newest
# kiro-ide-*.tar.gz in ~/Downloads is offered as the default).
# Installs to ~/.local/share/kiro-ide, with a kiro-ide launcher, a desktop
# entry and an icon. Everything stays inside the user's home.

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

INSTALL_DIR="$HOME/.local/share/kiro-ide"
BIN_DIR="$HOME/.local/bin"
DESKTOP_FILE="$HOME/.local/share/applications/kiro-ide.desktop"
ICON_FILE="$HOME/.local/share/icons/hicolor/256x256/apps/kiro-ide.png"
ICON_URL="https://raw.githubusercontent.com/lobehub/lobe-icons/refs/heads/master/packages/static-png/light/kiro-color.png"

# Sets TARBALL from the argument, the environment or a prompt.
chooseArchive() {
    TARBALL="${1:-${KIRO_IDE_TARBALL:-}}"
    if [ -z "$TARBALL" ]; then
        newest="$(ls -t "$HOME"/Downloads/kiro-ide-*.tar.gz 2>/dev/null | head -n 1 || true)"
        printf "%b\n" "${CYAN}Download the Universal Linux .tar.gz from https://kiro.dev first.${RC}"
        printf "%b" "${YELLOW}Path to the kiro-ide .tar.gz${newest:+ [$newest]}: ${RC}"
        readMenuChoice TARBALL || TARBALL=""
        TARBALL="${TARBALL:-$newest}"
    fi
    if [ ! -f "$TARBALL" ]; then
        printf "%b\n" "${RED}Archive not found: ${TARBALL:-none given}${RC}"
        exit 1
    fi
}

findKiroBin() {
    for candidate in "$INSTALL_DIR/kiro" "$INSTALL_DIR/kiro-ide" "$INSTALL_DIR/bin/kiro"; do
        if [ -f "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    find "$INSTALL_DIR" -maxdepth 3 -type f -name kiro | head -n 1
}

writeDesktopEntry() {
    icon="$ICON_FILE"
    mkdir -p "$(dirname "$ICON_FILE")" "$(dirname "$DESKTOP_FILE")"
    if ! curl -fsSL "$ICON_URL" -o "$ICON_FILE" 2>/dev/null; then
        printf "%b\n" "${YELLOW}Icon download failed, using a generic icon${RC}"
        rm -f "$ICON_FILE"
        icon="utilities-terminal"
    fi
    printf '%s\n' "[Desktop Entry]" "Type=Application" "Name=Kiro IDE" \
        "Comment=Kiro IDE, AI-powered development environment" "Exec=$1 %F" "Icon=$icon" \
        "Terminal=false" "Categories=Development;IDE;TextEditor;" \
        "MimeType=text/plain;inode/directory;" "StartupNotify=true" "StartupWMClass=kiro" \
        "Keywords=kiro;ide;ai;coding;editor;" >"$DESKTOP_FILE"
    ideRefreshDesktop
}

# Put ~/.local/bin on PATH in the shell rc files that exist.
persistPath() {
    for rc_file in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile" "$HOME/.bash_profile"; do
        [ -f "$rc_file" ] || continue
        if ! grep -q 'Kiro IDE / local bin' "$rc_file"; then
            printf '\n%s\n%s\n' '# Kiro IDE / local bin (managed by linutil)' 'export PATH="$HOME/.local/bin:$PATH"' >>"$rc_file"
            printf "%b\n" "${GREEN}PATH added to $rc_file${RC}"
        fi
    done
}

chooseArchive "$1"
printf "%b\n" "${GREEN}Using $TARBALL${RC}"
if isDryRun; then
    printf "%b\n" "${YELLOW}[dry-run] would unpack it to $INSTALL_DIR and write the launcher, icon and desktop entry${RC}"
    exit 0
fi

ideMkTmp
if ! ideExtractArchive "$TARBALL" "$INSTALL_DIR"; then
    printf "%b\n" "${RED}Extraction failed, the archive may be corrupt${RC}"
    exit 1
fi

kiro_bin="$(findKiroBin)"
if [ -z "$kiro_bin" ]; then
    printf "%b\n" "${RED}No kiro executable found in $INSTALL_DIR${RC}"
    exit 1
fi
if [ "$kiro_bin" != "$INSTALL_DIR/kiro" ]; then
    mv "$kiro_bin" "$INSTALL_DIR/kiro"
fi
chmod +x "$INSTALL_DIR/kiro"

mkdir -p "$BIN_DIR"
ln -sf "$INSTALL_DIR/kiro" "$BIN_DIR/kiro-ide"
writeDesktopEntry "$INSTALL_DIR/kiro"
persistPath

printf "%b\n" "${GREEN}Kiro IDE installed in $INSTALL_DIR${RC}"
printf "%b\n" "${CYAN}Start it from the app menu or run 'kiro-ide' (open a new shell if ~/.local/bin was not on PATH).${RC}"
