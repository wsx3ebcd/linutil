#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# make build-greeter (unprivileged) rebuilds lightdm-gtk with the avatar on
# top. The package is then installed and version-locked so updates keep it.
installGreeter() {
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    cd "$RAHUL_REPO_DIR/lightdm"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] make build-greeter, install the RPM, dnf versionlock add lightdm-gtk${RC}"
        return 0
    fi
    if ! command_exists rpmbuild; then
        printf "%b\n" "${RED}rpmbuild is missing: sudo dnf install rpm-build, then sudo dnf builddep lightdm-gtk${RC}"
        exit 1
    fi
    make build-greeter

    topdir="${TOPDIR:-$HOME/rpmbuild-dwm-greeter}"
    rpm_file=$(find "$topdir/RPMS" -name 'lightdm-gtk-[0-9]*dwm1*.rpm' ! -name '*debug*' 2>/dev/null | sort | tail -n 1)
    if [ -z "$rpm_file" ]; then
        printf "%b\n" "${RED}No dwm1 greeter RPM found under $topdir/RPMS${RC}"
        exit 1
    fi
    printf "%b\n" "${CYAN}Built $rpm_file${RC}"
    # light-locker depends on lightdm-gobject; keep it in the same transaction so a
    # greeter swap can never leave the screen lock missing. Never dnf remove lightdm.
    "$ESCALATION_TOOL" "$PACKAGER" install -y "$rpm_file" light-locker
    if command_exists dnf && "$ESCALATION_TOOL" dnf versionlock --help >/dev/null 2>&1; then
        "$ESCALATION_TOOL" dnf versionlock add lightdm-gtk
    else
        printf "%b\n" "${YELLOW}dnf versionlock is not available, pin lightdm-gtk yourself${RC}"
    fi
}

checkEnv --no-aur
installGreeter
