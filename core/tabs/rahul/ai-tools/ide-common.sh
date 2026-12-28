#!/bin/sh -e

# Shared helpers for the desktop AI tool installers (IDEs and apps).
# Source after ../../common-script.sh. It also loads ai-common.sh, so the
# AI CLI helpers (installNpmGlobal, installViaScript) are available too.
# Honors RAHUL_DRY_RUN=1: downloads and changes are only printed.

. ./ai-common.sh

IDE_TMP=""

ideCleanup() {
    [ -z "$IDE_TMP" ] || rm -rf "$IDE_TMP"
    aiCleanup
}
trap ideCleanup EXIT

# ideMkTmp [DIR]: private temp directory in $IDE_TMP, removed on exit.
ideMkTmp() {
    IDE_TMP="$(mktemp -d "${1:-${TMPDIR:-/tmp}}/ide-setup.XXXXXX")"
}

# ideYesNo PROMPT [y|n]: ask a question, return 0 for yes. Without input
# (EOF) the default is used.
ideYesNo() {
    default="${2:-n}"
    if [ "$default" = y ]; then hint="[Y/n]"; else hint="[y/N]"; fi
    printf "%b" "${YELLOW}$1 $hint: ${RC}"
    ide_answer=""
    readMenuChoice ide_answer || ide_answer=""
    case "${ide_answer:-$default}" in
        y | Y | yes | YES) return 0 ;;
        *) return 1 ;;
    esac
}

# ideDownload URL FILE
ideDownload() {
    printf "%b\n" "${CYAN}Downloading $1${RC}"
    curl -fL --retry 3 -sS -o "$2" "$1"
}

# ideRefreshDesktop: refresh the user's desktop and icon caches.
ideRefreshDesktop() {
    if command_exists update-desktop-database; then
        update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
    fi
    if command_exists gtk-update-icon-cache && [ -d "$HOME/.local/share/icons/hicolor" ]; then
        gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
    fi
}

# ideExtractArchive FILE DEST: extract a tar.gz into a new DEST directory.
# The archive is unpacked into a temp dir first, so a bad archive never
# destroys the existing install. A single top-level directory is stripped.
ideExtractArchive() {
    stage="$IDE_TMP/extract"
    rm -rf "$stage"
    mkdir -p "$stage"
    tar -xzf "$1" -C "$stage" || return 1
    if [ "$(find "$stage" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ] && [ -d "$(find "$stage" -mindepth 1 -maxdepth 1)" ]; then
        stage="$(find "$stage" -mindepth 1 -maxdepth 1)"
    fi
    rm -rf "$2"
    mkdir -p "$(dirname "$2")"
    mv "$stage" "$2"
}

# ideReleaseUrls REPO: print the download URLs of the latest GitHub release.
# Uses the API, then the release page when the API is rate limited.
ideReleaseUrls() {
    api="$(curl -fsSL --connect-timeout 5 --max-time 15 "https://api.github.com/repos/$1/releases/latest" 2>/dev/null || true)"
    urls="$(printf '%s\n' "$api" | sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    if [ -n "$urls" ]; then
        printf '%s\n' "$urls"
        return 0
    fi
    tag="$(curl -sIL --connect-timeout 5 --max-time 15 -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest" 2>/dev/null | sed 's#.*/##')"
    if [ -z "$tag" ] || [ "$tag" = latest ]; then
        return 1
    fi
    curl -fsSL --connect-timeout 5 --max-time 15 "https://github.com/$1/releases/expanded_assets/$tag" 2>/dev/null |
        grep -o 'href="[^"]*/releases/download/[^"]*"' |
        sed -e 's/^href="//' -e 's/"$//' -e 's#^/#https://github.com/#'
}

# ideInstallPackageFile FILE: install a local rpm or deb with the system manager.
ideInstallPackageFile() {
    case "$PACKAGER" in
        dnf | yum) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y "$1" ;;
        zypper) rahulRun "$ESCALATION_TOOL" zypper --non-interactive install --allow-unsigned-rpm "$1" ;;
        apt-get | nala) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y "$1" ;;
    esac
}

# ideInstallGithubApp NAME REPO RPM_RE DEB_RE APPIMAGE_RE APPIMAGE_FILE [AUR_PKG]
# Install a desktop app from its GitHub release: the native package on
# dnf, yum, zypper and apt; the AUR package on Arch when yay or paru exists;
# otherwise (or when no package is published) the AppImage, saved as
# APPIMAGE_FILE. Sets IDE_VIA to pkg, aur or appimage.
# shellcheck disable=SC2034
ideInstallGithubApp() {
    name="$1"
    repo="$2"
    rpm_re="$3"
    deb_re="$4"
    img_re="$5"
    img_file="$6"
    aur_pkg="${7:-}"
    ideMkTmp

    if [ -n "$aur_pkg" ] && [ "$PACKAGER" = pacman ]; then
        for helper in yay paru; do
            command_exists "$helper" || continue
            printf "%b\n" "${YELLOW}Installing $aur_pkg from the AUR with $helper${RC}"
            if rahulRun "$helper" -S --needed --noconfirm "$aur_pkg"; then
                IDE_VIA=aur
                return 0
            fi
            printf "%b\n" "${YELLOW}AUR install failed, using the AppImage${RC}"
            break
        done
    fi

    urls="$(ideReleaseUrls "$repo" || true)"
    if [ -z "$urls" ]; then
        printf "%b\n" "${RED}Could not read the latest $name release from github.com/$repo${RC}"
        exit 1
    fi

    case "$PACKAGER" in
        dnf | yum | zypper) pkg_re="$rpm_re"; ext=rpm ;;
        apt-get | nala) pkg_re="$deb_re"; ext=deb ;;
        *) pkg_re=""; ext="" ;;
    esac

    if [ -n "$pkg_re" ]; then
        url="$(printf '%s\n' "$urls" | grep -E "$pkg_re" | head -n 1 || true)"
        if [ -n "$url" ]; then
            printf "%b\n" "${YELLOW}Installing the $name $ext package${RC}"
            if isDryRun; then
                printf "%b\n" "${YELLOW}[dry-run] download $url and install it with $PACKAGER${RC}"
            else
                ideDownload "$url" "$IDE_TMP/app.$ext"
                ideInstallPackageFile "$IDE_TMP/app.$ext"
            fi
            IDE_VIA=pkg
            return 0
        fi
        printf "%b\n" "${YELLOW}No $ext package in the release, using the AppImage${RC}"
    fi

    url="$(printf '%s\n' "$urls" | grep -E "$img_re" | head -n 1 || true)"
    if [ -z "$url" ]; then
        printf "%b\n" "${RED}No AppImage for $ARCH in the $name release${RC}"
        exit 1
    fi
    printf "%b\n" "${YELLOW}Installing the $name AppImage to $img_file${RC}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] download $url to $img_file${RC}"
    else
        mkdir -p "$(dirname "$img_file")"
        ideDownload "$url" "$img_file"
        chmod +x "$img_file"
    fi
    IDE_VIA=appimage
}
