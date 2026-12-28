#!/bin/sh -e

# Google Antigravity: Desktop App, IDE and the 'agy' CLI, installed side by
# side under ~/.local. Also removes them and signs the App out while keeping
# local conversations.
#
# Menu, or one action as the first argument:
#   --app --ide --cli --all              install or update
#   --uninstall-app --uninstall-ide --uninstall-cli
#   --sign-out                           sign the App out, keep conversations
#   --erase                              remove all three and delete local data
# Install or update keeps logins, settings and conversations.
# IDE archive: a "Antigravity IDE.tar.gz" in ~/Downloads is reused, or set
# ANTIGRAVITY_IDE_TARBALL to a path.

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

# Pinned releases. Bump both the version and its build id when Google ships
# a new one (the download URL needs both).
VERSION_APP="2.38.0"
BUILD_APP="4725664708952064"
VERSION_IDE="2.6.0"
BUILD_IDE="5526304964083712"
APP_URL_BASE="https://storage.googleapis.com/antigravity-public/antigravity-hub"
IDE_URL_BASE="https://edgedl.me.gvt1.com/edgedl/release2/j0qc3/antigravity/stable"
ICON_URL="https://res.cloudinary.com/utehls4u/image/upload/v1793682047/Google-Antigravity-Icon-Full-Color_eosfko.png"

APP_DIR="$HOME/.local/antigravity-app"
IDE_DIR="$HOME/.local/antigravity-ide"
BIN_DIR="$HOME/.local/bin"
DESKTOP_DIR="$HOME/.local/share/applications"
ICON_DIR="$HOME/.local/share/icons/hicolor/256x256/apps"

case "$ARCH" in
    x86_64) PLATFORM="linux-x64" ;;
    aarch64) PLATFORM="linux-arm" ;;
    *)
        printf "%b\n" "${RED}Unsupported architecture: $ARCH${RC}"
        exit 1
        ;;
esac

# ── Processes ────────────────────────────────────────────────────────────────

# PIDs of this user's processes named $1 whose executable lives in the App
# directory, so the IDE is never touched when the App is stopped.
appPids() {
    for pid in $(pgrep -u "$(id -u)" -ix "$1" 2>/dev/null || true); do
        exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || continue
        case "${exe% (deleted)}" in
            "$APP_DIR"/*) printf '%s\n' "$pid" ;;
        esac
    done
}

# Ask the Electron app to quit first, then its language server.
stopApp() {
    for proc in antigravity language_server; do
        for pid in $(appPids "$proc"); do
            kill -TERM "$pid" 2>/dev/null || true
        done
        for _ in 1 2 3 4 5; do
            [ -n "$(appPids "$proc")" ] || break
            sleep 1
        done
        if [ -n "$(appPids "$proc")" ]; then
            printf "%b\n" "${RED}Antigravity Desktop is still running. Quit it and retry.${RC}"
            return 1
        fi
    done
}

stopIde() {
    pkill -x antigravity-ide 2>/dev/null || true
}

stopCli() {
    pkill -f 'agy ' 2>/dev/null || true
}

# ── Install ──────────────────────────────────────────────────────────────────

installIcon() {
    mkdir -p "$ICON_DIR"
    if ! curl -fsSL --retry 3 "$ICON_URL" -o "$1" 2>/dev/null; then
        found="$(find "$APP_DIR" "$IDE_DIR" -iname '*antigravity*.png' 2>/dev/null | head -n 1)"
        if [ -n "$found" ]; then
            cp "$found" "$1"
        else
            printf "%b\n" "${YELLOW}No icon available, the launcher gets a default one${RC}"
        fi
    fi
}

# writeLauncher COMMAND TARGET: ~/.local/bin/COMMAND that starts TARGET.
writeLauncher() {
    mkdir -p "$BIN_DIR"
    printf '%s\n' '#!/bin/sh' "exec \"$2\" \"\$@\"" >"$BIN_DIR/$1"
    chmod +x "$BIN_DIR/$1"
}

# writeDesktopEntry COMMAND NAME COMMENT CATEGORIES WMCLASS ARG ICON
writeDesktopEntry() {
    mkdir -p "$DESKTOP_DIR"
    printf '%s\n' "[Desktop Entry]" "Version=1.0" "Type=Application" "Name=$2" "Comment=$3" \
        "Exec=$BIN_DIR/$1 $6" "TryExec=$BIN_DIR/$1" "Icon=$7" "Terminal=false" \
        "Categories=$4" "StartupNotify=true" "StartupWMClass=$5" >"$DESKTOP_DIR/$1.desktop"
}

# Fetch an archive, trying a local copy of the IDE first.
getArchive() {
    for candidate in "${ANTIGRAVITY_IDE_TARBALL:-}" "$HOME/Downloads/Antigravity IDE.tar.gz" \
        "$HOME/Downloads/Antigravity-IDE.tar.gz" "$HOME/Downloads/antigravity-ide.tar.gz"; do
        [ "$1" = ide ] && [ -s "$candidate" ] || continue
        if tar -tzf "$candidate" 2>/dev/null | grep -qiE '(^|/)antigravity-ide$'; then
            printf "%b\n" "${GREEN}Using local archive $candidate${RC}"
            cp "$candidate" "$3"
            return 0
        fi
        printf "%b\n" "${YELLOW}Ignoring $candidate: no antigravity-ide inside${RC}"
    done
    ideDownload "$2" "$3"
}

# installBundle app|ide
installBundle() {
    kind="$1"
    if [ "$kind" = app ]; then
        label="Antigravity Desktop App $VERSION_APP"
        dir="$APP_DIR"
        url="$APP_URL_BASE/$VERSION_APP-$BUILD_APP/$PLATFORM/Antigravity.tar.gz"
        exe_name="antigravity"
    else
        label="Antigravity IDE $VERSION_IDE"
        dir="$IDE_DIR"
        url="$IDE_URL_BASE/$VERSION_IDE-$BUILD_IDE/$PLATFORM/Antigravity%20IDE.tar.gz"
        exe_name="antigravity-ide"
    fi
    printf "%b\n" "${CYAN}Installing $label${RC}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] download $url and unpack it to $dir${RC}"
        return 0
    fi

    mkdir -p "$HOME/.local"
    ideMkTmp "$HOME/.local"
    getArchive "$kind" "$url" "$IDE_TMP/bundle.tar.gz"
    mkdir "$IDE_TMP/x"
    tar -xzf "$IDE_TMP/bundle.tar.gz" -C "$IDE_TMP/x"

    exe="$(find "$IDE_TMP/x" \( -type f -o -type l \) -iname "$exe_name" | head -n 1)"
    if [ -z "$exe" ]; then
        printf "%b\n" "${RED}No $exe_name executable in the archive. First entries:${RC}"
        tar -tzf "$IDE_TMP/bundle.tar.gz" | head -n 30
        exit 1
    fi
    root="$IDE_TMP/x"
    if [ "$kind" = ide ]; then
        # The IDE root is the directory that holds resources/app/product.json.
        root="$(dirname "$exe")"
        while [ "$root" != "$IDE_TMP/x" ] && [ ! -f "$root/resources/app/product.json" ]; do
            root="$(dirname "$root")"
        done
    fi
    rel="${exe#"$root"/}"

    if [ "$kind" = app ]; then stopApp; else stopIde; fi
    rm -rf "$dir"
    mv "$root" "$dir"
    chmod u+x "$dir/$rel"

    icon="$ICON_DIR/$exe_name.png"
    installIcon "$icon"
    [ -f "$icon" ] || icon="applications-development"
    writeLauncher "$exe_name" "$dir/$rel"
    if [ "$kind" = app ]; then
        printf '%s\n' "$VERSION_APP" >"$dir/.release-version"
        writeDesktopEntry antigravity Antigravity "Google Antigravity Agent Workspace" \
            "Development;Utility;" Antigravity %U "$icon"
    else
        printf '%s\n' "$VERSION_IDE" >"$dir/antigravity-release-version"
        writeDesktopEntry antigravity-ide "Antigravity IDE" "Google Antigravity standalone development environment" \
            "Development;IDE;TextEditor;" antigravity-ide %F "$icon"
    fi
    ideRefreshDesktop
    printf "%b\n" "${GREEN}$label installed. Run '$exe_name' or use the app menu.${RC}"
}

installCli() {
    stopCli
    installViaScript "Antigravity CLI" agy https://antigravity.google/cli/install.sh bash
}

# ── Remove ───────────────────────────────────────────────────────────────────

# removeShellLines: drop the lines the CLI installer added to shell rc files.
removeShellLines() {
    for rc in "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile" "$HOME/.zshrc"; do
        [ -f "$rc" ] || continue
        sed -i '/# Added by Antigravity CLI installer/{n;d}' "$rc"
        sed -i '/# Added by Antigravity CLI installer/d' "$rc"
    done
}

# profileDirs: every place the App keeps its Electron profile.
profileDirs() {
    for base in "$HOME/.config" "$HOME/.cache" "${XDG_CONFIG_HOME:-}" "${XDG_CACHE_HOME:-}"; do
        case "$base" in
            /*) printf '%s\n%s\n' "$base/Antigravity" "$base/antigravity" ;;
        esac
    done
}

# removeBundle app|ide ERASE: ERASE=1 also deletes settings and caches.
removeBundle() {
    kind="$1"
    erase="${2:-0}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] remove the Antigravity $kind${RC}"
        return 0
    fi
    if [ "$kind" = app ]; then
        stopApp
        rm -rf "$APP_DIR" /opt/antigravity
        rm -f "$BIN_DIR/antigravity" "$DESKTOP_DIR/antigravity.desktop" "$ICON_DIR/antigravity.png"
        if [ "$erase" = 1 ]; then
            profileDirs | while read -r profile; do rm -rf "$profile"; done
            rm -rf "$HOME/.gemini/antigravity"
        fi
    else
        stopIde
        rm -rf "$IDE_DIR" /opt/antigravity-ide "$HOME/.local/antigravity"
        rm -f "$BIN_DIR/antigravity-ide" "$DESKTOP_DIR/antigravity-ide.desktop" "$ICON_DIR/antigravity-ide.png"
        if [ "$erase" = 1 ]; then
            rm -rf "$HOME/.config/antigravity-ide" "$HOME/.cache/antigravity-ide" \
                "$HOME/.antigravity-ide" "$HOME/.gemini/antigravity-ide"
        fi
    fi
    printf "%b\n" "${GREEN}Antigravity $kind removed${RC}"
}

removeCli() {
    erase="${1:-0}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] remove the Antigravity CLI${RC}"
        return 0
    fi
    stopCli
    rm -f "$BIN_DIR/agy"
    [ ! -w /usr/local/bin ] || rm -f /usr/local/bin/agy
    removeShellLines
    if [ "$erase" = 1 ]; then
        rm -rf "$HOME/.gemini/antigravity-cli"
    fi
    printf "%b\n" "${GREEN}Antigravity CLI removed. In an open shell run 'hash -r' or open a new one.${RC}"
}

eraseAll() {
    printf "%b\n" "${RED}This removes the App, IDE and CLI and deletes local conversations and artifacts.${RC}"
    printf "%b" "Type ERASE to continue: "
    confirm=""
    readMenuChoice confirm || confirm=""
    if [ "$confirm" != ERASE ]; then
        printf "%b\n" "${YELLOW}Aborted${RC}"
        return 0
    fi
    removeBundle app 1
    removeBundle ide 1
    removeCli 1
}

# ── Sign out of the App, keep conversations ──────────────────────────────────

# Ask the running language server to log out (CSRF token goes through stdin,
# not the command line).
logoutServer() {
    [ -n "$(appPids language_server)" ] && [ ! -L "$1/daemon" ] || return 0
    for hub in "$1"/daemon/hub_*.json; do
        [ -f "$hub" ] && [ ! -L "$hub" ] || continue
        port="${hub##*/hub_}"
        port="${port%.json}"
        pid="$(jq -er --arg port "$port" 'select((.httpPort | tostring) == $port) | .pid | numbers' "$hub" 2>/dev/null)" || continue
        appPids language_server | grep -qxF "$pid" || continue
        header="$(jq -er '.csrfToken | strings | select(test("\\A[A-Za-z0-9_-]+\\z")) | "X-Codeium-Csrf-Token: " + .' "$hub" 2>/dev/null)" || continue
        if printf '%s\n' "$header" | curl -q --noproxy '*' -sf --max-time 5 -o /dev/null --header @- \
            -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1' --data '{}' \
            "http://127.0.0.1:$port/exa.language_server_pb.LanguageServerService/AuthLogout"; then
            printf "%b\n" "${GREEN}The App accepted the sign-out request${RC}"
        else
            printf "%b\n" "${YELLOW}Sign-out request failed, clearing the saved login instead${RC}"
        fi
    done
}

keyringItems() {
    if reply="$(LC_ALL=C gdbus call --session --timeout 5 --dest org.freedesktop.secrets \
        --object-path /org/freedesktop/secrets --method org.freedesktop.Secret.Service.SearchItems \
        "{'service': 'gemini', 'username': 'antigravity'}" 2>&1)"; then
        printf '%s\n' "$reply"
    else
        case "$reply" in
            *org.freedesktop.DBus.Error.ServiceUnknown*) printf '%s\n' '(@ao [], @ao [])' ;;
            *) return 1 ;;
        esac
    fi
}

clearKeyring() {
    items="$(keyringItems)" || items=""
    [ "$items" != '(@ao [], @ao [])' ] || return 0
    if [ -n "$items" ] && command_exists secret-tool; then
        timeout 15 secret-tool clear service gemini username antigravity >/dev/null 2>&1 || true
        [ "$(keyringItems)" != '(@ao [], @ao [])' ] || return 0
    fi
    printf "%b\n" "${RED}Could not clear the Antigravity account from Secret Service. Install secret-tool, unlock the keyring and retry.${RC}"
    return 1
}

# clearBrowserSession DIR: cookies and web storage of one Electron profile.
clearBrowserSession() {
    [ ! -L "$1" ] && [ ! -L "$1/Network" ] || return 1
    rm -rf "$1/Local Storage" "$1/Session Storage" "$1/Cache" "$1/Code Cache" "$1/GPUCache"
    rm -f "$1"/Cookies* "$1"/Network/Cookies* "$1/Trust Tokens" "$1/Trust Tokens-journal"
}

# clearLoginFields FILE: drop the last-login keys from app_storage.json.
clearLoginFields() {
    [ ! -L "$1" ] || return 1
    [ -f "$1" ] || return 0
    out="$(mktemp "$1.sign-out.XXXXXX")" || return 1
    if jq -e 'objects | with_entries(select(.key | startswith("agy.onboarding.lastLogin") | not))' "$1" >"$out" 2>/dev/null; then
        if cmp -s "$1" "$out"; then rm -f "$out"; else mv -f "$out" "$1"; fi
    else
        rm -f "$out"
        return 1
    fi
}

signOut() {
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] sign the Antigravity App out${RC}"
        return 0
    fi
    for tool in curl jq gdbus pgrep; do
        command_exists "$tool" || {
            printf "%b\n" "${RED}Sign-out needs '$tool'${RC}"
            return 1
        }
    done
    data="$HOME/.gemini/antigravity"
    logoutServer "$data"
    stopApp || return 1
    clearKeyring || return 1

    # Keep the installation id and the onboarding state; remove the tokens.
    rm -f "$HOME/.gemini/jetski-standalone-oauth-token"
    [ -L "$data/daemon" ] || rm -f "$data"/daemon/hub_*.json

    for profile in $(profileDirs); do
        [ -d "$profile" ] || continue
        if [ -L "$profile" ] || [ -L "$profile/Partitions" ] ||
            ! clearLoginFields "$profile/app_storage.json" ||
            ! clearBrowserSession "$profile"; then
            printf "%b\n" "${RED}Could not clear the login state in $profile${RC}"
            return 1
        fi
        rm -f "$profile/credential-user-scope"
        for part in "$profile"/Partitions/*; do
            [ -d "$part" ] || continue
            clearBrowserSession "$part" || return 1
        done
    done
    printf "%b\n" "${GREEN}Signed out. Conversations, summaries and artifacts are kept. Open the App to sign in again.${RC}"
}

# ── Menu ─────────────────────────────────────────────────────────────────────

installAll() {
    installBundle app
    installBundle ide
    installCli
}

uninstallMenu() {
    printf "%b\n" "${YELLOW}  1) Uninstall the CLI (agy)${RC}"
    printf "%b\n" "${YELLOW}  2) Uninstall the IDE${RC}"
    printf "%b\n" "${YELLOW}  3) Uninstall the Desktop App${RC}"
    printf "%b\n" "${RED}  4) Uninstall everything and erase local data${RC}"
    printf "%b" "${YELLOW}Choose [1-4]: ${RC}"
    choice=""
    readMenuChoice choice || choice=""
    case "$choice" in
        1) removeCli ;;
        2) removeBundle ide ;;
        3) removeBundle app ;;
        4) eraseAll ;;
        *) invalidChoice ;;
    esac
}

mainMenu() {
    printf "%b\n" "${GREEN}  1) IDE (v$VERSION_IDE) - standalone AI code editor${RC}"
    printf "%b\n" "${GREEN}  2) Agent/App (v$VERSION_APP) - Antigravity desktop workspace${RC}"
    printf "%b\n" "${GREEN}  3) CLI - the 'agy' terminal tool${RC}"
    printf "%b\n" "${GREEN}  4) All three, side by side${RC}"
    printf "%b\n" "${YELLOW}  5) Uninstall or reset${RC}"
    printf "%b\n" "${YELLOW}  6) Sign the App out, keep conversations${RC}"
    printf "%b\n" "${CYAN}  7) Quit${RC}"
    printf "%b" "${YELLOW}Choose [1-7, default 4]: ${RC}"
    choice=""
    readMenuChoice choice || choice=""
    case "${choice:-4}" in
        1) installBundle ide ;;
        2) installBundle app ;;
        3) installCli ;;
        4) installAll ;;
        5) uninstallMenu ;;
        6) signOut ;;
        7) exit 0 ;;
        *) invalidChoice ;;
    esac
}

case "${1:-}" in
    --ide) installBundle ide ;;
    --app | --agent) installBundle app ;;
    --cli) installCli ;;
    --all) installAll ;;
    --uninstall-ide) removeBundle ide ;;
    --uninstall-app) removeBundle app ;;
    --uninstall-cli) removeCli ;;
    --sign-out) signOut ;;
    --erase) eraseAll ;;
    *) mainMenu ;;
esac
