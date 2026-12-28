#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Read-only check that the live machine matches the dwm-titus repo
# (branding, quickshell, LightDM, wallpapers, prompt, ThinkPad batteries).
PASS=0
FAIL=0

check() {
    label="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        printf "%b\n" "${GREEN}[ok]${RC}   $label"
        PASS=$((PASS + 1))
    else
        printf "%b\n" "${RED}[fail]${RC} $label"
        FAIL=$((FAIL + 1))
    fi
}

fileExists() { [ -f "$1" ]; }
isSymlink() { [ -L "$1" ]; }
wallpaperCount() { [ "$(find "$HOME/Pictures/backgrounds" -maxdepth 1 -type f | wc -l)" -ge 80 ]; }
hasDisplay() { [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; }
# Starship installs to ~/.local/bin, which a fresh login may not have on PATH yet.
hasStarship() { PATH="$HOME/.local/bin:$PATH" command -v starship; }
# Checks that need a running desktop are skipped in a headless run.
checkGui() {
    if hasDisplay; then
        check "$@"
    else
        printf "%b\n" "${YELLOW}[skip]${RC} $1 (no display)"
    fi
}
hasStaticHostname() {
    name=$(hostnamectl --static 2>/dev/null || head -n 1 /etc/hostname 2>/dev/null || true)
    case "$name" in "" | fedora | localhost | localhost.localdomain) return 1 ;; esac
}
isThinkPad() { grep -qi thinkpad /sys/devices/virtual/dmi/id/product_family; }
starshipHasTheme() { head -2 "$HOME/.config/starship.toml" | grep -qi "$1"; }

runChecks() {
    # Use the clone when present; otherwise try the older ~/dwm-titus checkout.
    repo="$RAHUL_HOME/dwm-titus"
    [ -d "$repo" ] || repo="$HOME/dwm-titus"
    [ -d "$repo" ] || rahulSync dwm-titus
    [ -d "$repo" ] || repo="$RAHUL_HOME/dwm-titus"
    printf "%b\n" "${CYAN}=== dwm-titus checks against $repo ===${RC}"

    check "Panel logo installed" fileExists "$HOME/.config/quickshell/assets/rahul_logo.png"
    check "Two-tone R logo SVGs installed" fileExists "$HOME/.config/quickshell/assets/branding/rahuljangir-soft-notch-r-body.svg"
    check "LogoButton uses the R logo" grep -q rahuljangir-soft-notch-r "$HOME/.config/quickshell/panel/LogoButton.qml"
    checkGui "Quickshell running" pgrep -x quickshell
    check "LightDM wallpaper installed" fileExists /usr/share/pixmaps/dwm-titus-bare.jpg
    check "LightDM wallpaper matches repo" cmp -s /usr/share/pixmaps/dwm-titus-bare.jpg "$repo/lightdm/dwm-titus-bare.jpg"
    check "LightDM GTK css matches repo" cmp -s /usr/share/themes/Dwm-login/gtk-3.0/gtk.css "$repo/lightdm/themes/Dwm-login/gtk-3.0/gtk.css"
    check "Greeter conf matches repo" cmp -s /etc/lightdm/lightdm-gtk-greeter.conf "$repo/lightdm/gtk-greeter.conf"
    check "Static hostname set" hasStaticHostname
    check "LightDM default avatar" fileExists /usr/share/pixmaps/dwm-default-user.png
    check "Screen locker light-locker installed" command_exists light-locker
    check "light-locker-command installed" command_exists light-locker-command
    check "Wallpapers (80 or more)" wallpaperCount
    checkGui "feh wallpaper set" fileExists "$HOME/.fehbg"
    check ".bashrc is a symlink" isSymlink "$HOME/.bashrc"
    check "Starship installed" hasStarship
    check "Starship config exists" fileExists "$HOME/.config/starship.toml"
    if isThinkPad 2>/dev/null; then
        check "BAT0 present" fileExists /sys/class/power_supply/BAT0/capacity
        check "BAT1 present" fileExists /sys/class/power_supply/BAT1/capacity
        check "TLP active" systemctl is-active tlp
    fi

    printf "\n%b\n" "${CYAN}Passed: $PASS  Failed: $FAIL${RC}"
    [ "$FAIL" -eq 0 ]
}

runChecks
