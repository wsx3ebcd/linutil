#!/bin/sh -e

# Desktop Plus: GitHub Desktop fork with Copilot commit messages and
# GitLab/Bitbucket support. Installed from the project's own repositories.
# https://desktop-plus.org

. ../../common-script.sh
. ../rahul-common.sh

KEY_URL="https://gpg.desktop-plus.org/public.key"
RPM_URL="https://rpm.desktop-plus.org/"
APT_URL="https://apt.desktop-plus.org/"

isInstalled() {
    command_exists desktop-plus && return 0
    case "$PACKAGER" in
        dnf|zypper) rpm -q desktop-plus >/dev/null 2>&1 ;;
        apt-get|nala) dpkg-query -W desktop-plus >/dev/null 2>&1 ;;
        pacman) pacman -Q desktop-plus-bin >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

# Write the repo definition to a temp file, then install it with escalation.
installRpmRepo() {
    repo_file="$1"
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    cat >"$tmp" <<REPO
[desktop-plus]
name=Desktop Plus
baseurl=$RPM_URL
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=$KEY_URL
REPO
    rahulRun "$ESCALATION_TOOL" rpm --import "$KEY_URL"
    rahulInstallFile "$tmp" "$repo_file" 644
}

installApt() {
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    printf "deb [signed-by=/usr/share/keyrings/desktop-plus.gpg] %s stable main\n" "$APT_URL" >"$tmp/list"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] fetch $KEY_URL, dearmor to /usr/share/keyrings/desktop-plus.gpg${RC}"
    else
        curl -fsSL "$KEY_URL" -o "$tmp/key"
        "$ESCALATION_TOOL" gpg --dearmor --yes -o /usr/share/keyrings/desktop-plus.gpg "$tmp/key"
    fi
    rahulInstallFile "$tmp/list" /etc/apt/sources.list.d/desktop-plus.list 644
    rahulRun "$ESCALATION_TOOL" "$PACKAGER" update
    rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y desktop-plus
}

installDesktopPlus() {
    if isInstalled; then
        printf "%b\n" "${GREEN}Desktop Plus is already installed, nothing to do${RC}"
        return 0
    fi
    printf "%b\n" "${YELLOW}Installing Desktop Plus from the official repository${RC}"
    case "$PACKAGER" in
        dnf)
            installRpmRepo /etc/yum.repos.d/desktop-plus.repo
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y desktop-plus
            ;;
        zypper)
            installRpmRepo /etc/zypp/repos.d/desktop-plus.repo
            rahulRun "$ESCALATION_TOOL" zypper --gpg-auto-import-keys refresh
            rahulRun "$ESCALATION_TOOL" zypper install -y desktop-plus
            ;;
        apt-get|nala)
            command_exists gpg || rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y gnupg
            installApt
            ;;
        pacman)
            checkAURHelper
            rahulRun "$AUR_HELPER" -S --needed --noconfirm desktop-plus-bin
            ;;
        *)
            printf "%b\n" "${RED}Unsupported package manager: $PACKAGER. See https://desktop-plus.org${RC}"
            exit 1
            ;;
    esac
}

verifyInstall() {
    if isDryRun; then
        return 0
    fi
    if ! isInstalled; then
        printf "%b\n" "${RED}Desktop Plus is not installed, check the output above${RC}"
        exit 1
    fi
    printf "%b\n" "${GREEN}Desktop Plus is installed. Start it with: desktop-plus${RC}"
    printf "%b\n" "${CYAN}Sign in under File > Options > Accounts to use Copilot commit messages.${RC}"
}

checkEnv
installDesktopPlus
verifyInstall
