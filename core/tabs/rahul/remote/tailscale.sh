#!/bin/sh -e

. ../../common-script.sh
. ../rahul-common.sh

# Optional personal settings: ~/.config/rahul/remote.env (see remote.env.example).
RAHUL_REMOTE_ENV="${RAHUL_REMOTE_ENV:-$HOME/.config/rahul/remote.env}"
TS_HOSTNAME=""
TS_AUTHKEY=""
TS_LOGIN_SERVER=""
# shellcheck disable=SC1090
[ -r "$RAHUL_REMOTE_ENV" ] && . "$RAHUL_REMOTE_ENV"

askYesNo() {
    printf "%b" "${YELLOW}$1 [y/N]: ${RC}"
    answer=""
    readMenuChoice answer || return 1
    case "$answer" in
        y | Y | yes | YES) return 0 ;;
        *) return 1 ;;
    esac
}

backendState() {
    tailscale status --json 2>/dev/null |
        sed -n 's/.*"BackendState"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

isConnected() {
    command_exists tailscale && [ "$(backendState)" = "Running" ]
}

# The upstream installer is Tailscale's documented method; it adds the
# distro repo, so later updates come from the package manager.
installTailscale() {
    if command_exists tailscale; then
        printf "%b\n" "${GREEN}Tailscale is already installed${RC}"
        return 0
    fi
    printf "%b\n" "${YELLOW}Installing Tailscale with the official installer (tailscale.com/install.sh)${RC}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] curl -fsSL https://tailscale.com/install.sh | $ESCALATION_TOOL sh${RC}"
        return 0
    fi
    script=$(mktemp "${TMPDIR:-/tmp}/tailscale-install.XXXXXX")
    trap 'rm -f "$script"' EXIT
    curl -fsSL https://tailscale.com/install.sh -o "$script"
    "$ESCALATION_TOOL" sh "$script"
}

enableDaemon() {
    if ! command_exists systemctl; then
        printf "%b\n" "${YELLOW}No systemd here. Start tailscaled with your init system.${RC}"
        return 0
    fi
    printf "%b\n" "${YELLOW}Enabling tailscaled${RC}"
    rahulRun "$ESCALATION_TOOL" systemctl enable --now tailscaled
}

# Device name and auth key come from the env file, else are asked here.
askConnection() {
    if [ -z "$TS_HOSTNAME" ]; then
        default=$(hostname 2>/dev/null || printf "device")
        printf "%b" "${YELLOW}Device name in Tailscale [$default]: ${RC}"
        read -r TS_HOSTNAME || true
        TS_HOSTNAME="${TS_HOSTNAME:-$default}"
    fi
    case "$TS_HOSTNAME" in
        *[!A-Za-z0-9._-]*)
            printf "%b\n" "${RED}Name may only use letters, digits, dot, underscore and dash${RC}"
            exit 1
            ;;
    esac
    if [ -z "$TS_AUTHKEY" ]; then
        printf "%b\n" "${CYAN}Press Enter for browser login, or paste an auth key (hidden).${RC}"
        printf "%b" "${YELLOW}Auth key: ${RC}"
        if [ -t 0 ]; then
            old_stty=$(stty -g)
            stty -echo
            read -r TS_AUTHKEY || true
            stty "$old_stty"
            printf "\n"
        else
            read -r TS_AUTHKEY || true
        fi
    fi
}

connect() {
    askConnection
    set -- up "--hostname=$TS_HOSTNAME"
    [ -z "$TS_LOGIN_SERVER" ] || set -- "$@" "--login-server=$TS_LOGIN_SERVER"
    if isDryRun; then
        # Never print the key itself.
        printf "%b\n" "${YELLOW}[dry-run] tailscale $* ${TS_AUTHKEY:+--auth-key=***}${RC}"
        return 0
    fi
    [ -z "$TS_AUTHKEY" ] || set -- "$@" "--auth-key=$TS_AUTHKEY"
    "$ESCALATION_TOOL" tailscale "$@"
}

# Standard OpenSSH stays the SSH path unless you opt in to Tailscale SSH.
chooseSsh() {
    if askYesNo "Turn Tailscale SSH off (keep using plain OpenSSH)?"; then
        rahulRun "$ESCALATION_TOOL" tailscale set --ssh=false
    fi
}

setOperator() {
    user="${SUDO_USER:-$USER}"
    [ -n "$user" ] && [ "$user" != root ] || return 0
    askYesNo "Let $user manage Tailscale without sudo?" || return 0
    rahulRun "$ESCALATION_TOOL" tailscale set --operator="$user"
}

setupTray() {
    askYesNo "Start the Tailscale tray icon at login?" || return 0
    dir="$HOME/.config/autostart"
    file="$dir/tailscale-systray.desktop"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] write $file${RC}"
        return 0
    fi
    mkdir -p "$dir"
    cat >"$file" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Tailscale
Comment=Tailscale system tray
Exec=tailscale systray
Icon=tailscale
Terminal=false
DESKTOP
    printf "%b\n" "${GREEN}Wrote $file${RC}"
}

checkEnv --no-aur
installTailscale
enableDaemon
if isDryRun || ! isConnected; then
    askYesNo "Connect this device to a tailnet now?" && connect
else
    printf "%b\n" "${GREEN}Already connected, keeping the current enrollment${RC}"
fi
if command_exists tailscale; then
    chooseSsh
    setOperator
fi
setupTray
printf "%b\n" "${GREEN}Tailscale setup done. Check with: tailscale status${RC}"
