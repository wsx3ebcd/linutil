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
isDell5820() { grep -qi "Precision 5820" /sys/class/dmi/id/product_name; }
# Dell 5820 only: the live system matches the files in ./dell-5820 (bus IDs aside).
has5820Layout() { grep -q 'layout-1050' /etc/X11/xorg.conf.d/10-nvidia-display.conf && grep -q 'layout-1050' /etc/lightdm/lightdm.conf.d/50-dell-5820-xserver.conf; }
hasRpm() { rpm -q "$@"; }
isVersionLocked() { dnf versionlock list | grep -qx "Package name: $1"; }
# Built for the running kernel, or for the newest installed one (reboot pending).
hasNvidiaModule() {
    newest=$(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort -V | tail -n 1)
    modinfo nvidia || modinfo -k "$newest" nvidia
}
hasKernelArg() { grep -qF -- "$1" /proc/cmdline; }
starshipHasTheme() { head -2 "$HOME/.config/starship.toml" | grep -qi "$1"; }

# Read only: the repair belongs to Auto setup and "Check login".
loginHealthy() {
    if out=$(RAHUL_LOGIN_REPAIR=0 sh ./check-login.sh 2>&1); then
        return 0
    fi
    printf "%s\n" "$out" | grep -F '[fail]' | sed 's/^/       /'
    return 1
}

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
    printf "%b\n" "${CYAN}Login health${RC}"
    if loginHealthy; then
        printf "%b\n" "${GREEN}[ok]${RC}   LightDM session login (see Check login)"
        PASS=$((PASS + 1))
    else
        printf "%b\n" "${RED}[fail]${RC} LightDM session login (run Check login)"
        FAIL=$((FAIL + 1))
    fi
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

    if isDell5820 2>/dev/null; then
        check "5820: rpmfusion free and nonfree enabled" hasRpm rpmfusion-free-release rpmfusion-nonfree-release
        check "5820: nvidia 580xx akmod and CUDA userspace installed" hasRpm akmod-nvidia-580xx xorg-x11-drv-nvidia-580xx-cuda
        check "5820: nvidia module built (running or newest kernel)" hasNvidiaModule
        check "5820: nvidia-modprobe version-locked" isVersionLocked nvidia-modprobe
        check "5820: nvidia-persistenced version-locked" isVersionLocked nvidia-persistenced
        check "5820: nvidia-health-check timer enabled" systemctl is-enabled nvidia-health-check.timer
        check "5820: nvidia-health-check script installed" fileExists /usr/local/libexec/nvidia-health-check
        check "5820: GSP off" grep -qx 'options nvidia NVreg_EnableGpuFirmware=0' /etc/modprobe.d/nvidia-gsp.conf
        check "5820: nvidia-drm loaded early" grep -qx nvidia-drm /etc/modules-load.d/50-dell-5820-nvidia.conf
        check "5820: Xorg and LightDM layout-1050" has5820Layout
        check "5820: LightDM waits for the GPUs" fileExists /etc/systemd/system/lightdm.service.d/50-dell-5820-wait-gpu.conf
        check "5820: video=DP-1 on the running kernel" hasKernelArg 'video=DP-1:1920x1080@60'
        check "5820: nouveau blocked on the running kernel" hasKernelArg 'modprobe.blacklist=nouveau'
        check "5820: GRUB 1920x1080" grep -qx 'GRUB_GFXMODE=1920x1080' /etc/default/grub
        check "5820: gpu-boot-check installed" fileExists /usr/local/bin/gpu-boot-check
    fi

    printf "\n%b\n" "${CYAN}Passed: $PASS  Failed: $FAIL${RC}"
    [ "$FAIL" -eq 0 ]
}

runChecks
