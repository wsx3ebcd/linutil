#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh

# make build-greeter (unprivileged) rebuilds lightdm-gtk with the avatar on
# top. The package is then installed and version-locked so updates keep it.
installGreeter() {
    # Fedora only: builds from the source RPM (rpm-build, builddep, versionlock).
    if [ "$PACKAGER" != "dnf" ] || ! command_exists rpm; then
        printf "%b\n" "${RED}The patched LightDM greeter needs Fedora (dnf and rpm); $PACKAGER is not supported${RC}"
        exit 1
    fi
    rahulSync dwm-titus
    isDryRun && [ ! -d "$RAHUL_REPO_DIR/.git" ] && return 0
    cd "$RAHUL_REPO_DIR/lightdm"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] make build-greeter, install the RPM, dnf versionlock add lightdm-gtk${RC}"
        return 0
    fi
    # The greeter is built from the source RPM, so the build tools and the
    # build dependencies of lightdm-gtk must be present first.
    "$ESCALATION_TOOL" "$PACKAGER" install -y rpm-build dnf-plugins-core
    # build-greeter reads the stock lightdm-gtk version, so it must be installed.
    rpm -q lightdm-gtk >/dev/null 2>&1 || "$ESCALATION_TOOL" "$PACKAGER" install -y lightdm-gtk
    "$ESCALATION_TOOL" "$PACKAGER" builddep -y lightdm-gtk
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
