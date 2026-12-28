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

# Tray icon after login for this user (XDG autostart).
setupAutostart() {
    askYesNo "Start the RustDesk tray icon at login?" || return 0
    dir="$HOME/.config/autostart"
    file="$dir/rustdesk-tray.desktop"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] write $file${RC}"
        return 0
    fi
    mkdir -p "$dir"
    cat >"$file" <<DESKTOP
[Desktop Entry]
Type=Application
Name=RustDesk
Comment=RustDesk remote desktop (tray)
Exec=$(rustdeskCmd) --tray
Icon=rustdesk
Terminal=false
DESKTOP
    printf "%b\n" "${GREEN}Wrote $file${RC}"
}

checkEnv
installRustDesk
configureServer
setPassword
enableService
setupAutostart
printf "%b\n" "${GREEN}RustDesk setup done. Open it with: $(rustdeskCmd)${RC}"
