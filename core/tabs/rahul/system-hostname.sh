#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh
. ./rahul-flow.sh

# LightDM starts with the boot name. When DHCP renames the machine a few
# seconds later, the first login fails (the X auth cookie holds the old name)
# and LightDM restarts. A static hostname stops the rename.
#   RAHUL_HOSTNAME  name to set, skips the question

currentStatic() {
    name=$(hostnamectl --static 2>/dev/null || true)
    [ -n "$name" ] || name=$(head -n 1 /etc/hostname 2>/dev/null || true)
    printf "%s" "$name"
}

isWeakName() {
    case "$1" in
        "" | fedora | localhost | localhost.localdomain) return 0 ;;
    esac
    return 1
}

isValidName() {
    case "$1" in
        "" | -* | *- | *[!a-z0-9-]*) return 1 ;;
    esac
    [ "${#1}" -le 63 ]
}

setStaticHostname() {
    checkEnv --no-aur
    current=$(currentStatic)
    if ! isWeakName "$current"; then
        printf "%b\n" "${GREEN}Static hostname is already set: $current${RC}"
        return 0
    fi
    transient=$(hostname 2>/dev/null || true)
    if isWeakName "$transient"; then
        detectMachine
        default="$RAHUL_DETECTED"
    else
        default="$transient"
    fi
    name="${RAHUL_HOSTNAME:-}"
    if [ -z "$name" ]; then
        printf "Static hostname [Enter = %s]: " "$default"
        reply=""
        readMenuChoice reply || reply=""
        name="${reply:-$default}"
    fi
    if ! isValidName "$name" || isWeakName "$name"; then
        printf "%b\n" "${RED}Invalid hostname: $name (use a-z, 0-9, -)${RC}"
        exit 1
    fi
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] $ESCALATION_TOOL hostnamectl set-hostname $name${RC}"
        return 0
    fi
    if ! "$ESCALATION_TOOL" hostnamectl set-hostname "$name" 2>/dev/null; then
        printf "%b\n" "${YELLOW}hostnamectl failed, writing /etc/hostname${RC}"
        printf "%s\n" "$name" | "$ESCALATION_TOOL" tee /etc/hostname >/dev/null
    fi
    printf "%b\n" "${GREEN}Static hostname set: $name${RC}"
    printf "%b\n" "${CYAN}NetworkManager keeps a static name; no change needed. Reboot to apply to LightDM.${RC}"
}

setStaticHostname
