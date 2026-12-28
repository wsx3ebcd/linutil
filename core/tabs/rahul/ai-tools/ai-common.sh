#!/bin/sh -e

# Shared helpers for the AI CLI installers. Source after ../../common-script.sh.
# Each installer calls one install function; it announces, installs or
# updates, then reports whether the command is on PATH.
# Honors RAHUL_DRY_RUN=1 (nothing is changed, commands are printed).

. ../rahul-common.sh

AI_TMP=""

aiCleanup() {
    [ -z "$AI_TMP" ] || rm -f "$AI_TMP"
}
trap aiCleanup EXIT

# aiAnnounce NAME CMD
aiAnnounce() {
    if command_exists "$2"; then
        printf "%b\n" "${GREEN}$1 is installed at $(command -v "$2"), updating${RC}"
    else
        printf "%b\n" "${YELLOW}Installing $1${RC}"
    fi
}

# aiReport NAME CMD: the final result line.
aiReport() {
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] $1 not changed${RC}"
    elif command_exists "$2"; then
        printf "%b\n" "${GREEN}$1 is ready. Run '$2' to start.${RC}"
    else
        printf "%b\n" "${YELLOW}$1 was installed but '$2' is not in PATH yet.${RC}"
        printf "%b\n" "${CYAN}Open a new shell, or add the bin directory named in the installer output above to PATH.${RC}"
    fi
}

# Install npm with the system package manager when it is missing.
aiNeedNpm() {
    command_exists npm && return 0
    printf "%b\n" "${YELLOW}npm is missing, installing Node.js${RC}"
    case "$PACKAGER" in
        dnf) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y nodejs-npm ;;
        apt-get | nala) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y npm ;;
        pacman) rahulRun "$ESCALATION_TOOL" "$PACKAGER" -S --needed --noconfirm npm ;;
        zypper) rahulRun "$ESCALATION_TOOL" "$PACKAGER" --non-interactive install npm ;;
        *)
            printf "%b\n" "${RED}Install Node.js and npm first, then run this again${RC}"
            exit 1
            ;;
    esac
}

# installNpmGlobal NAME CMD PACKAGE
installNpmGlobal() {
    aiAnnounce "$1" "$2"
    aiNeedNpm
    if isDryRun && ! command_exists npm; then
        printf "%b\n" "${YELLOW}[dry-run] npm install -g $3${RC}"
        aiReport "$1" "$2"
        return 0
    fi
    # Escalate only when the global prefix is not writable by this user.
    prefix="$(npm config get prefix 2>/dev/null || printf /usr)"
    if [ -w "$prefix/bin" ] || [ -z "$ESCALATION_TOOL" ]; then
        rahulRun npm install -g "$3" --no-progress --no-fund --no-audit
    else
        rahulRun "$ESCALATION_TOOL" npm install -g "$3" --no-progress --no-fund --no-audit
    fi
    aiReport "$1" "$2"
}

# installViaScript NAME CMD URL [SHELL]
# Runs the vendor's documented installer. It is downloaded to a temp file
# first, and its progress-bar flag is dropped so the TUI is not flooded.
installViaScript() {
    aiAnnounce "$1" "$2"
    shell="${4:-bash}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] download $3 and run it with $shell${RC}"
        aiReport "$1" "$2"
        return 0
    fi
    if ! command_exists curl; then
        printf "%b\n" "${RED}curl is required${RC}"
        exit 1
    fi
    AI_TMP="$(mktemp)"
    curl -fsSL -o "$AI_TMP" "$3"
    sed -i 's/--progress-bar/-s/g' "$AI_TMP"
    "$shell" "$AI_TMP"
    aiReport "$1" "$2"
}

# installUvTool NAME CMD PACKAGE
installUvTool() {
    aiAnnounce "$1" "$2"
    if ! command_exists uv; then
        printf "%b\n" "${RED}uv is required. Install it from https://docs.astral.sh/uv/ and run this again${RC}"
        exit 1
    fi
    rahulRun uv tool install "$3" --python 3.12 --force
    aiReport "$1" "$2"
}
