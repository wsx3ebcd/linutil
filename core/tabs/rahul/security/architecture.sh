#!/bin/sh -e

# Set up the RahulOS workspace: a git vault (<work>/.work), the project
# folders next to it and the .agent / AGENTS.md symlinks that point into it.
#
# The vault remote is private, so it is not stored here. Put VAULT_REMOTE in
# ~/.config/rahul/security.env (see security.env.example) or enter it when asked.

. ../../common-script.sh
. ../rahul-common.sh

ENV_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/rahul/security.env"
# Domains: workspace folder|vault folder
SCOPES="personal-projacts|04-personal-projacts office-projacts|02-office-projacts client-projacts|03-client-projacts youtube|08-youtube-projacts opensource-projacts|10-opensource-projacts"
VAULT_DIRS="00-soul/data 00-soul/schema 01-inbox 02-office-projacts/_agent 03-client-projacts/_agent
04-personal-projacts/_agent 05-knowledge 06-resources/config 06-resources/git-hooks
06-resources/project-brain/contracts 06-resources/project-brain/recipes 06-resources/scripts
06-resources/skills 06-resources/standards 06-resources/templates/buddy-agent
06-resources/templates/project-agent 07-archive 08-youtube-projacts/_agent
10-opensource-projacts/_agent _agent/boot _agent/context _agent/memory/daily _agent/policy
_agent/proposals _agent/reports _agent/rules _agent/runtime _agent/skills _agent/state
_agent/subagents _agent/v2 _agent/workflows _agent/workspace _adapters _autoskill/skills _symlinks/v2"

step() {
    printf "\n%b\n" "${CYAN}$*${RC}"
}

loadSettings() {
    if [ -r "$ENV_FILE" ]; then
        # shellcheck disable=SC1090
        . "$ENV_FILE"
        printf "%b\n" "${GREEN}Read settings from $ENV_FILE${RC}"
    fi
    WORK_DIR="${WORK_DIR:-$HOME/work}"
    VAULT_BRANCH="${VAULT_BRANCH:-master}"
    VAULT_DIR="$WORK_DIR/.work"
    if [ -z "${VAULT_REMOTE:-}" ]; then
        printf "%b" "${CYAN}Vault git remote (Enter for a local vault without a remote): ${RC}"
        readMenuChoice VAULT_REMOTE || VAULT_REMOTE=""
    fi
}

# Offer the GitHub SSH setup, which a git@ remote needs.
offerSshSetup() {
    case "$VAULT_REMOTE" in
        git@*|ssh://*) ;;
        *) return 0 ;;
    esac
    printf "%b" "${CYAN}Run the GitHub SSH setup first? [y/N]: ${RC}"
    readMenuChoice answer || answer=""
    case "$answer" in
        y|Y)
            export RAHUL_DRY_RUN
            (cd ../git && sh ./github-ssh.sh)
            ;;
    esac
}

setVaultRemote() {
    [ -n "$VAULT_REMOTE" ] || return 0
    if git -C "$VAULT_DIR" remote get-url origin >/dev/null 2>&1; then
        rahulRun git -C "$VAULT_DIR" remote set-url origin "$VAULT_REMOTE"
    else
        rahulRun git -C "$VAULT_DIR" remote add origin "$VAULT_REMOTE"
    fi
}

setupVault() {
    step "Vault at $VAULT_DIR"
    rahulRun mkdir -p "$WORK_DIR"
    if [ -d "$VAULT_DIR/.git" ]; then
        setVaultRemote
        if [ -n "$VAULT_REMOTE" ]; then
            rahulRun env GIT_TERMINAL_PROMPT=0 git -C "$VAULT_DIR" pull --ff-only ||
                printf "%b\n" "${YELLOW}Pull failed (SSH key, access or local changes). Continuing${RC}"
        fi
    elif [ ! -d "$VAULT_DIR" ] && [ -n "$VAULT_REMOTE" ]; then
        rahulRun git clone "$VAULT_REMOTE" "$VAULT_DIR"
    else
        printf "%b\n" "${YELLOW}No clone possible, starting a local git repository${RC}"
        rahulRun mkdir -p "$VAULT_DIR"
        rahulRun git -C "$VAULT_DIR" init
        if [ -n "$VAULT_REMOTE" ]; then
            setVaultRemote
            if rahulRun env GIT_TERMINAL_PROMPT=0 git -C "$VAULT_DIR" fetch origin "$VAULT_BRANCH"; then
                rahulRun git -C "$VAULT_DIR" checkout -B "$VAULT_BRANCH" "origin/$VAULT_BRANCH"
            else
                printf "%b\n" "${YELLOW}Fetch failed, the vault stays empty for now${RC}"
            fi
        fi
    fi
}

makeFolders() {
    step "Vault folders and workspace folders"
    for dir in $VAULT_DIRS; do
        rahulRun mkdir -p "$VAULT_DIR/$dir"
    done
    for scope in $SCOPES; do
        rahulRun mkdir -p "$WORK_DIR/${scope%%|*}"
    done
}

# link TARGET LINK: create or refresh a symlink, never replace a real file.
link() {
    if [ -e "$2" ] && [ ! -L "$2" ]; then
        printf "%b\n" "${YELLOW}$2 exists and is not a link, left alone${RC}"
        return 0
    fi
    rahulRun ln -sfn "$1" "$2"
    printf "%b\n" "${GREEN}$2 -> $1${RC}"
}

makeLinks() {
    step "Agent symlinks"
    [ -d "$VAULT_DIR/_agent" ] && link ".work/_agent" "$WORK_DIR/.agent"
    if [ -f "$VAULT_DIR/_agent/AGENTS.md" ]; then
        link ".work/_agent/AGENTS.md" "$WORK_DIR/AGENTS.md"
        link "_agent/AGENTS.md" "$VAULT_DIR/AGENTS.md"
    fi
    for scope in $SCOPES; do
        ws="$WORK_DIR/${scope%%|*}"
        vs="${scope#*|}"
        [ -d "$VAULT_DIR/$vs/_agent" ] || continue
        link "../.work/$vs/_agent" "$ws/.agent"
        if [ -f "$VAULT_DIR/$vs/_agent/AGENTS.md" ]; then
            link ".agent/AGENTS.md" "$ws/AGENTS.md"
        fi
    done
    tool="$VAULT_DIR/tools/v2/haraka-symlinks.sh"
    if [ -x "$tool" ]; then
        rahulRun "$tool" apply ||
            printf "%b\n" "${YELLOW}haraka-symlinks reported warnings, usually fine on a first run${RC}"
    fi
}

checkEnv --no-aur
if ! command_exists git; then
    printf "%b\n" "${RED}git is required, install it and run this again${RC}"
    exit 1
fi
loadSettings
offerSshSetup
setupVault
makeFolders
makeLinks
printf "\n%b\n" "${GREEN}Architecture ready. Vault: $VAULT_DIR, workspace: $WORK_DIR${RC}"
