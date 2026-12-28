#!/bin/sh -e

# Cursor editor from Cursor's own package repositories, so the package
# manager keeps it updated.

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

KEY_URL="https://downloads.cursor.com/keys/anysphere.asc"

# installRpmRepo FILE: write the dnf/zypper repo definition (only when changed).
installRpmRepo() {
    ideMkTmp
    printf '%s\n' "[cursor]" "name=Cursor" "baseurl=https://downloads.cursor.com/yumrepo" \
        "enabled=1" "gpgcheck=1" "repo_gpgcheck=0" "gpgkey=$KEY_URL" >"$IDE_TMP/cursor.repo"
    rahulInstallFile "$IDE_TMP/cursor.repo" "$1" 644
}

installAptRepo() {
    ideMkTmp
    rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y curl gpg
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] add the Cursor apt key and /etc/apt/sources.list.d/cursor.list${RC}"
        return 0
    fi
    curl -fsSL "$KEY_URL" | gpg --dearmor --yes -o "$IDE_TMP/cursor.gpg"
    printf '%s\n' "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/cursor.gpg] https://downloads.cursor.com/aptrepo stable main" >"$IDE_TMP/cursor.list"
    rahulInstallFile "$IDE_TMP/cursor.gpg" /usr/share/keyrings/cursor.gpg 644
    rahulInstallFile "$IDE_TMP/cursor.list" /etc/apt/sources.list.d/cursor.list 644
    rahulRun "$ESCALATION_TOOL" "$PACKAGER" update
}

installCursor() {
    case "$PACKAGER" in
        dnf | yum)
            installRpmRepo /etc/yum.repos.d/cursor.repo
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y cursor
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" upgrade -y cursor
            ;;
        zypper)
            installRpmRepo /etc/zypp/repos.d/cursor.repo
            rahulRun "$ESCALATION_TOOL" zypper --gpg-auto-import-keys --non-interactive refresh cursor
            rahulRun "$ESCALATION_TOOL" zypper --non-interactive install cursor
            ;;
        apt-get | nala)
            installAptRepo
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y cursor
            ;;
        pacman)
            for helper in yay paru; do
                if command_exists "$helper"; then
                    rahulRun "$helper" -S --needed --noconfirm cursor-bin
                    return 0
                fi
            done
            printf "%b\n" "${RED}Install yay or paru first, or download Cursor from https://cursor.com/download${RC}"
            exit 1
            ;;
        *)
            printf "%b\n" "${RED}Unsupported package manager: $PACKAGER. Download Cursor from https://cursor.com/download${RC}"
            exit 1
            ;;
    esac
}

if command_exists cursor; then
    printf "%b\n" "${GREEN}Cursor is installed: $(cursor --version 2>/dev/null | head -n 1)${RC}"
    ideYesNo "Check for updates?" y || exit 0
fi

installCursor
ideRefreshDesktop

if isDryRun; then
    printf "%b\n" "${YELLOW}[dry-run] Cursor not changed${RC}"
elif command_exists cursor; then
    printf "%b\n" "${GREEN}Cursor is ready. Run 'cursor' or open it from the app menu.${RC}"
else
    printf "%b\n" "${RED}Cursor was installed but the 'cursor' command is missing${RC}"
    exit 1
fi
