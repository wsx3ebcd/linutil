#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# Login health: LightDM -> session file -> dwm-session. Every link must exist.
#   RAHUL_LOGIN_REPAIR  1 (default) = reinstall a missing target from the
#                       dwm-titus clone; 0 = report only
#   RAHUL_DWM_PREFIX  prefix for a rebuilt dwm.desktop (default /usr/local)
#   RAHUL_XSESSIONS_DIR, RAHUL_XGREETERS_DIR, RAHUL_LIGHTDM_CONF,
#   RAHUL_LIGHTDM_CONF_D, RAHUL_XINITRC  paths (test overrides)
XSESSIONS="${RAHUL_XSESSIONS_DIR:-/usr/share/xsessions}"
WSESSIONS="${RAHUL_WSESSIONS_DIR:-/usr/share/wayland-sessions}"
XGREETERS="${RAHUL_XGREETERS_DIR:-/usr/share/xgreeters}"
LDM_CONF="${RAHUL_LIGHTDM_CONF:-/etc/lightdm/lightdm.conf}"
LDM_CONF_D="${RAHUL_LIGHTDM_CONF_D:-/etc/lightdm/lightdm.conf.d}"
XINITRC="${RAHUL_XINITRC:-$HOME/.xinitrc}"
REPAIR="${RAHUL_LOGIN_REPAIR:-1}"
BAD=0
GOOD=0

ok() {
    printf "%b\n" "${GREEN}[ok]${RC}   $1"
    GOOD=$((GOOD + 1))
}

bad() {
    printf "%b\n" "${RED}[fail]${RC} $1"
    BAD=$((BAD + 1))
}

# confValue KEY: last KEY=value in lightdm.conf and its drop-ins (comments skipped).
confValue() {
    for f in "$LDM_CONF" "$LDM_CONF_D"/*.conf; do
        [ -r "$f" ] || continue
        sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$f"
    done | tail -n 1
}

# Find the clone to repair from. Sets LOGIN_REPO or leaves it empty.
findRepo() {
    LOGIN_REPO=""
    for d in "$RAHUL_HOME/dwm-titus" "$HOME/dwm-titus"; do
        if [ -f "$d/dwm.desktop" ] && [ -f "$d/scripts/dwm-session" ]; then
            LOGIN_REPO="$d"
            return 0
        fi
    done
    return 1
}

# repairTarget TARGET: put a missing session script back from the clone.
repairTarget() {
    [ "$REPAIR" = 1 ] || return 1
    findRepo || return 1
    src="$LOGIN_REPO/scripts/$(basename "$1")"
    [ -f "$src" ] || return 1
    [ -n "${ESCALATION_TOOL:-}" ] || checkEnv --no-aur
    printf "%b\n" "${YELLOW}Repairing $1 from $LOGIN_REPO${RC}"
    rahulInstallFile "$src" "$1" 755 || return 1
    isDryRun || [ -x "$1" ]
}

# checkSessionFile FILE: the Exec target of a session file must run.
checkSessionFile() {
    exe=$(sed -n 's/^Exec=//p' "$1" | head -n 1 | cut -d' ' -f1)
    if [ -z "$exe" ]; then
        bad "$1 has no Exec line"
        return
    fi
    case "$exe" in
        /*) path="$exe" ;;
        *) path=$(command -v "$exe" 2>/dev/null || true) ;;
    esac
    if [ -n "$path" ] && [ -x "$path" ] && [ -f "$path" ]; then
        ok "$1 runs $exe"
    elif [ -n "$path" ] && repairTarget "$path"; then
        ok "$1 runs $exe (repaired)"
    else
        bad "$1 runs $exe, which is missing or not executable. Login will fail. Fix: reinstall dwm-titus (make install) or run Auto setup."
    fi
}

# checkNamedSession KEY: a session named in the LightDM config needs a file.
checkNamedSession() {
    name=$(confValue "$1")
    [ -n "$name" ] || return 0
    for dir in "$XSESSIONS" "$WSESSIONS"; do
        if [ -f "$dir/$name.desktop" ]; then
            ok "$1=$name has $dir/$name.desktop"
            return 0
        fi
    done
    if [ "$REPAIR" = 1 ] && [ "$name" = dwm ] && findRepo; then
        [ -n "${ESCALATION_TOOL:-}" ] || checkEnv --no-aur
        printf "%b\n" "${YELLOW}Repairing $XSESSIONS/dwm.desktop from $LOGIN_REPO${RC}"
        tmp=$(mktemp)
        sed "s|@PREFIX@|${RAHUL_DWM_PREFIX:-/usr/local}|g" "$LOGIN_REPO/dwm.desktop" >"$tmp"
        rahulInstallFile "$tmp" "$XSESSIONS/dwm.desktop" 644 || true
        rm -f "$tmp"
        if [ -f "$XSESSIONS/dwm.desktop" ]; then
            ok "$1=$name has $XSESSIONS/dwm.desktop (repaired)"
            checkSessionFile "$XSESSIONS/dwm.desktop"
            return 0
        fi
    fi
    bad "$1=$name but $name.desktop is not in $XSESSIONS or $WSESSIONS. Fix: reinstall dwm-titus or set a session that exists."
}

checkLogin() {
    printf "%b\n" "${CYAN}=== Login health (LightDM -> dwm) ===${RC}"
    found=0
    for f in "$XSESSIONS"/dwm*.desktop; do
        [ -e "$f" ] || continue
        found=1
        checkSessionFile "$f"
    done

    checkNamedSession user-session
    checkNamedSession autologin-session
    # Counted after the named-session repair, which may recreate dwm.desktop.
    [ "$found" = 1 ] || [ -e "$XSESSIONS/dwm.desktop" ] || bad "No dwm*.desktop in $XSESSIONS. Fix: reinstall dwm-titus."

    greeter=$(confValue greeter-session)
    if [ -n "$greeter" ]; then
        if [ -f "$XGREETERS/$greeter.desktop" ]; then
            ok "greeter-session=$greeter has $XGREETERS/$greeter.desktop"
        else
            bad "greeter-session=$greeter but $XGREETERS/$greeter.desktop is missing. Fix: reinstall the greeter (LightDM patched greeter step)."
        fi
    fi

    if [ -f "$XINITRC" ]; then
        if grep -v '^[[:space:]]*#' "$XINITRC" | grep -q 'dwm'; then
            ok "$XINITRC runs dwm"
        else
            bad "$XINITRC exists but does not run dwm. startx would not start the desktop."
        fi
    fi

    printf "\n%b\n" "${CYAN}Login checks: passed $GOOD, failed $BAD${RC}"
    [ "$BAD" -eq 0 ]
}

checkLogin
