#!/bin/sh -e

# Steps shared by the Auto setup and the single parts of the Rahul tab.
# Source after ../common-script.sh and ./rahul-common.sh. Every step calls an
# existing helper script of this folder; nothing is copied.
#
#   RAHUL_PROFILE  auto | laptop | desktop   skip the machine menu
#   RAHUL_MYBASH   yes | no                  skip "Install mybash?"
#   RAHUL_THEME    <starship theme>          skip the profile picker
#   RAHUL_DMI_DIR  default /sys/class/dmi/id (test override)
#   RAHUL_POWER_DIR default /sys/class/power_supply (test override)

RAHUL_FAILED=""

# askChoice TITLE DEFAULT_KEY key=label ...  -> ASK_RESULT
# Enter takes the default. A number or a key picks that item. End of input
# takes the default, so piped runs never hang.
askChoice() {
    title="$1"
    def="$2"
    shift 2
    printf "%b\n" "${CYAN}$title${RC}"
    i=1
    for item in "$@"; do
        mark=" "
        [ "${item%%=*}" = "$def" ] && mark="*"
        printf "  %s %s) %s\n" "$mark" "$i" "${item#*=}"
        i=$((i + 1))
    done
    tries=0
    while [ "$tries" -lt 3 ]; do
        printf "Choose [Enter = %s]: " "$def"
        reply=""
        readMenuChoice reply || reply=""
        if [ -z "$reply" ]; then
            ASK_RESULT="$def"
            return 0
        fi
        i=1
        for item in "$@"; do
            if [ "$reply" = "$i" ] || [ "$reply" = "${item%%=*}" ]; then
                ASK_RESULT="${item%%=*}"
                return 0
            fi
            i=$((i + 1))
        done
        tries=$((tries + 1))
        printf "%b\n" "${YELLOW}Not on the menu${RC}"
    done
    ASK_RESULT="$def"
}

# askYesNo QUESTION DEFAULT(y|n) -> returns 0 for yes
askYesNo() {
    if [ "${2:-y}" = "y" ]; then hint="Y/n"; else hint="y/N"; fi
    printf "%s [%s] " "$1" "$hint"
    reply=""
    readMenuChoice reply || reply=""
    case "${reply:-$2}" in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

isThinkPad() {
    grep -qi thinkpad "${RAHUL_DMI_DIR:-/sys/class/dmi/id}/product_family" 2>/dev/null
}

# Sets RAHUL_DETECTED (laptop|desktop) and RAHUL_DETECT_WHY.
detectMachine() {
    dmi="${RAHUL_DMI_DIR:-/sys/class/dmi/id}"
    chassis=$(cat "$dmi/chassis_type" 2>/dev/null || true)
    RAHUL_DETECT_WHY="chassis $chassis"
    case "$chassis" in
        8 | 9 | 10 | 11 | 14 | 30 | 31 | 32) RAHUL_DETECTED=laptop ;;
        3 | 4 | 5 | 6 | 7 | 13 | 15 | 16 | 17 | 23 | 24 | 25 | 34 | 35 | 36) RAHUL_DETECTED=desktop ;;
        *)
            RAHUL_DETECT_WHY="battery check, chassis '${chassis:-none}' is unclear"
            RAHUL_DETECTED=desktop
            for bat in "${RAHUL_POWER_DIR:-/sys/class/power_supply}"/BAT*; do
                [ -d "$bat" ] && RAHUL_DETECTED=laptop
            done
            ;;
    esac
}

# Sets RAHUL_KIND to laptop or desktop.
chooseMachine() {
    detectMachine
    label=Desktop
    [ "$RAHUL_DETECTED" = laptop ] && label=Laptop
    printf "%b\n" "${GREEN}Found: $label (auto)${RC} ${CYAN}[$RAHUL_DETECT_WHY]${RC}"
    case "${RAHUL_PROFILE:-}" in
        laptop | desktop) RAHUL_KIND="$RAHUL_PROFILE" ;;
        auto) RAHUL_KIND="$RAHUL_DETECTED" ;;
        *)
            askChoice "Machine type" "$RAHUL_DETECTED" "laptop=Laptop" "desktop=Desktop"
            RAHUL_KIND="$ASK_RESULT"
            ;;
    esac
    printf "%b\n" "${CYAN}Using: $RAHUL_KIND${RC}"
}

# Ask sudo once and keep the ticket alive until this shell ends.
sudoOnce() {
    if isDryRun || [ "$(id -u)" = "0" ] || [ "$ESCALATION_TOOL" != "sudo" ]; then
        return 0
    fi
    printf "%b\n" "${YELLOW}Asking for sudo once${RC}"
    sudo -v
    (while kill -0 "$$" 2>/dev/null; do
        sudo -n true 2>/dev/null || exit 0
        sleep 50
    done) &
}

# runStep LABEL SCRIPT: a failed step is recorded and the flow goes on.
runStep() {
    printf "\n%b\n" "${CYAN}=== $1 ===${RC}"
    if sh "./$2"; then
        printf "%b\n" "${GREEN}[ok] $1${RC}"
    else
        printf "%b\n" "${RED}[failed] $1${RC}"
        RAHUL_FAILED="$RAHUL_FAILED
  - $1"
    fi
}

stepDwmTitus() {
    runStep "dwm-titus dev" system-dwm-titus.sh
    runStep "R logo and quickshell assets" look-assets.sh
    runStep "Wallpapers" look-wallpapers.sh
}

stepHostname() {
    runStep "Static hostname" system-hostname.sh
}

# Dell Precision 5820 only: GPU layout, kernel args, early nvidia load. Other
# machines skip it without noise (the script itself refuses them too).
isDell5820() {
    grep -qi "Precision 5820" "${RAHUL_DMI_DIR:-/sys/class/dmi/id}/product_name" 2>/dev/null
}

stepDell5820() {
    if isDell5820; then
        runStep "Dell Precision 5820 GPU and boot fixes" hw-dell-5820.sh
    fi
}

stepLightdm() {
    runStep "LightDM theme, wallpaper, avatar" system-lightdm-theme.sh
    if ! command_exists rpm; then
        printf "%b\n" "${YELLOW}No rpm here: patched greeter skipped (Fedora only)${RC}"
    elif rpm -q --qf '%{RELEASE}\n' lightdm-gtk 2>/dev/null | grep -q dwm1; then
        printf "%b\n" "${GREEN}Patched greeter is already installed${RC}"
    else
        runStep "LightDM patched greeter" system-lightdm-greeter.sh
    fi
    # A lightdm remove/reinstall drops light-locker as a dependent; put it back.
    if command_exists rpm && ! rpm -q light-locker >/dev/null 2>&1; then
        if isDryRun; then
            printf "%b\n" "${YELLOW}[dry-run] $ESCALATION_TOOL $PACKAGER install -y light-locker${RC}"
        else
            "$ESCALATION_TOOL" "$PACKAGER" install -y light-locker
        fi
    fi
}

# stepMachine KIND: both get polkit and inotify; laptops get the rest.
stepMachine() {
    runStep "Polkit power rule" fix-polkit.sh
    runStep "inotify 512" fix-inotify.sh
    if [ "$1" = laptop ]; then
        runStep "Backlight udev rule" fix-backlight.sh
        runStep "Video group" fix-video-group.sh
        runStep "Wi-Fi power save off" thinkpad-wifi-powersave.sh
        runStep "Battery state (the panel shows it by itself)" thinkpad-batteries.sh
        if isThinkPad; then
            runStep "ThinkPad charge limits" thinkpad-charge-limits.sh
        fi
    else
        printf "%b\n" "${CYAN}Desktop: no backlight, video group, Wi-Fi or battery rules${RC}"
    fi
}

stepProfile() {
    runStep "dwm-profile $1" "profile-$1.sh"
}

# The theme names are the real mybash palettes (starship-theme list).
# dwm-profile office still applies nord; this picker applies kagaz instead.
chooseTheme() {
    if [ -n "${RAHUL_THEME:-}" ]; then
        RAHUL_PICKED="$RAHUL_THEME"
        return 0
    fi
    case "$1" in
        laptop) def=jharokha ;;
        desktop) def=rangrez ;;
        *) def=jharokha ;;
    esac
    askChoice "Starship profile" "$def" \
        "jharokha=Laptop (Jharokha)" "rangrez=Desktop (Rangrez)" \
        "kagaz=Office (Kagaz)" "peacock=Server local (Peacock)" \
        "haveli=Server cloud (Haveli)"
    RAHUL_PICKED="$ASK_RESULT"
}

# stepMybash KIND: install mybash, then apply the picked theme.
stepMybash() {
    runStep "mybash dev" system-mybash.sh
    chooseTheme "$1"
    printf "%b\n" "${CYAN}Theme: $RAHUL_PICKED${RC}"
    export RAHUL_STARSHIP_THEME="$RAHUL_PICKED"
    runStep "Starship theme $RAHUL_PICKED" look-starship-theme.sh
}

# Repairs a missing LightDM session target from the dwm-titus clone, or fails.
stepLogin() {
    runStep "Login health (LightDM -> dwm)" check-login.sh
}

stepChecks() {
    printf "\n%b\n" "${CYAN}=== Bindings check ===${RC}"
    if sh ./checks-bindings.sh; then
        printf "%b\n" "${GREEN}Bindings check: PASS${RC}"
    else
        printf "%b\n" "${RED}Bindings check: FAIL${RC}"
        RAHUL_FAILED="$RAHUL_FAILED
  - Bindings check"
    fi
}

# finish: one summary, exit 1 when a step failed.
finish() {
    if [ -n "$RAHUL_FAILED" ]; then
        printf "\n%b\n" "${RED}Done with failures:${RAHUL_FAILED}${RC}"
        exit 1
    fi
    printf "\n%b\n" "${GREEN}All steps passed${RC}"
}
