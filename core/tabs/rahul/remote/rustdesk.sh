#!/bin/sh -e

. ../../common-script.sh
. ../rahul-common.sh

# Optional personal settings: ~/.config/rahul/remote.env (see remote.env.example).
RAHUL_REMOTE_ENV="${RAHUL_REMOTE_ENV:-$HOME/.config/rahul/remote.env}"
RUSTDESK_SERVER=""
RUSTDESK_KEY=""
# shellcheck disable=SC1090
[ -r "$RAHUL_REMOTE_ENV" ] && . "$RAHUL_REMOTE_ENV"

RUSTDESK_RELEASES="https://github.com/rustdesk/rustdesk/releases"

askYesNo() {
    printf "%b" "${YELLOW}$1 [y/N]: ${RC}"
    answer=""
    readMenuChoice answer || return 1
    case "$answer" in
        y | Y | yes | YES) return 0 ;;
        *) return 1 ;;
    esac
}

# Latest release tag, taken from the redirect (no API rate limit).
latestTag() {
    curl -sIL --connect-timeout 10 --max-time 20 -o /dev/null -w '%{url_effective}' \
        "$RUSTDESK_RELEASES/latest" | sed 's#.*/##'
}

installRpm() {
    tag=$(latestTag)
    case "$tag" in
        '' | latest)
            printf "%b\n" "${RED}Could not find the latest RustDesk release${RC}"
            return 1
            ;;
    esac
    url="$RUSTDESK_RELEASES/download/$tag/rustdesk-$tag-0.$ARCH.rpm"
    printf "%b\n" "${YELLOW}Installing RustDesk $tag from $url${RC}"
    rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y "$url"
}

installDeb() {
    tag=$(latestTag)
    case "$tag" in
        '' | latest)
            printf "%b\n" "${RED}Could not find the latest RustDesk release${RC}"
            return 1
            ;;
    esac
    deb=$(mktemp "${TMPDIR:-/tmp}/rustdesk.XXXXXX.deb")
    trap 'rm -f "$deb"' EXIT
    url="$RUSTDESK_RELEASES/download/$tag/rustdesk-$tag-$ARCH.deb"
    printf "%b\n" "${YELLOW}Downloading $url${RC}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] apt-get install $deb${RC}"
        return 0
    fi
    curl -fL --progress-bar "$url" -o "$deb"
    "$ESCALATION_TOOL" "$PACKAGER" install -y "$deb"
}

installFlatpak() {
    printf "%b\n" "${YELLOW}Installing RustDesk from Flathub${RC}"
    isDryRun || checkFlatpak
    rahulRun flatpak install -y flathub com.rustdesk.RustDesk
}

installRustDesk() {
    if command_exists rustdesk; then
        printf "%b\n" "${GREEN}RustDesk is already installed${RC}"
        return 0
    fi
    case "$PACKAGER" in
        dnf | yum) installRpm ;;
        apt-get | nala) installDeb ;;
        pacman)
            if [ -n "$AUR_HELPER" ] && command_exists "$AUR_HELPER"; then
                rahulRun "$AUR_HELPER" -S --needed --noconfirm rustdesk-bin
            else
                installFlatpak
            fi
            ;;
        *) installFlatpak ;;
    esac
}

# Run-time command for the installed flavour.
rustdeskCmd() {
    if command_exists rustdesk; then
        printf "rustdesk"
    else
        printf "flatpak run com.rustdesk.RustDesk"
    fi
}

# Point the client at a private relay, only when the env file names one.
configureServer() {
    [ -n "$RUSTDESK_SERVER" ] || return 0
    command_exists rustdesk || return 0
    printf "%b\n" "${YELLOW}Using the relay server from $RAHUL_REMOTE_ENV${RC}"
    rahulRun "$ESCALATION_TOOL" rustdesk --option custom-rendezvous-server "$RUSTDESK_SERVER"
    rahulRun "$ESCALATION_TOOL" rustdesk --option relay-server "$RUSTDESK_SERVER"
    if [ -n "$RUSTDESK_KEY" ]; then
        rahulRun "$ESCALATION_TOOL" rustdesk --option key "$RUSTDESK_KEY"
    fi
}

# Unattended access: asked at run time, never stored.
setPassword() {
    command_exists rustdesk || return 0
    askYesNo "Set a permanent password for unattended access?" || return 0
    printf "%b" "${YELLOW}Password (hidden): ${RC}"
    pw=""
    if [ -t 0 ]; then
        old_stty=$(stty -g)
        stty -echo
        read -r pw || true
        stty "$old_stty"
        printf "\n"
    else
        read -r pw || true
    fi
    [ -n "$pw" ] || return 0
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] rustdesk --password ***${RC}"
        return 0
    fi
    "$ESCALATION_TOOL" rustdesk --password "$pw"
}

enableService() {
    command_exists rustdesk || return 0
    command_exists systemctl || return 0
    systemctl list-unit-files rustdesk.service 2>/dev/null | grep -q rustdesk || return 0
    askYesNo "Start RustDesk at boot (rustdesk.service)?" || return 0
    rahulRun "$ESCALATION_TOOL" systemctl enable --now rustdesk.service
}

# The server starts its own tray icon; a second autostart entry only adds a
# duplicate. Park an old one from earlier versions of this script.
removeTrayAutostart() {
    file="$HOME/.config/autostart/rustdesk-tray.desktop"
    [ -f "$file" ] || return 0
    isDryRun && { printf "%b\n" "${YELLOW}[dry-run] mv $file $file.disabled${RC}"; return 0; }
    mv -f "$file" "$file.disabled"
    printf "%b\n" "${GREEN}Disabled the old tray autostart ($file.disabled)${RC}"
}

# rustdesk.service runs as root and serves the login screen (LightDM greeter,
# it reads the greeter X auth itself) and starts the user server after login.
# A separate user unit that also runs "rustdesk --server" would compete with it.
warnUserUnit() {
    command_exists systemctl || return 0
    systemctl --user is-enabled rustdesk-x11.service >/dev/null 2>&1 || return 0
    printf "%b\n" "${YELLOW}User unit rustdesk-x11.service is enabled; with rustdesk.service use one of them: systemctl --user disable --now rustdesk-x11${RC}"
}

checkEnv
installRustDesk
configureServer
setPassword
enableService
removeTrayAutostart
warnUserUnit
printf "%b\n" "${GREEN}RustDesk setup done. Open it with: $(rustdeskCmd)${RC}"
