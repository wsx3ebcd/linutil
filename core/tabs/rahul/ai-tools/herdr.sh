#!/bin/sh -e

# Herdr (terminal agent multiplexer) with the AI tools it hosts: Gemini CLI,
# Antigravity CLI, optional AionUi, Herdr integrations for the agents found
# on PATH, the Herdr agent skill and a launcher that opens Herdr in a
# workspace directory.
#
# Workspace directory: HERDR_WORKDIR from ~/.config/rahul/herdr.env (see
# herdr.env.example), else asked (default: your home directory).
# Safe to re-run: an existing Herdr config is kept.

. ../../common-script.sh
. ./ide-common.sh

checkEnv --no-aur

ENV_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/rahul/herdr.env"
# shellcheck disable=SC1090
[ ! -r "$ENV_FILE" ] || . "$ENV_FILE"

HERDR_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/herdr"
LAUNCHER="$HOME/.local/bin/herdr-workspace"
export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH"

chooseWorkdir() {
    if [ -z "$HERDR_WORKDIR" ]; then
        printf "%b" "${YELLOW}Directory Herdr should start in [$HOME]: ${RC}"
        readMenuChoice HERDR_WORKDIR || HERDR_WORKDIR=""
        HERDR_WORKDIR="${HERDR_WORKDIR:-$HOME}"
    fi
    case "$HERDR_WORKDIR" in
        *[\"\$\`]*) ;;
        /*) return 0 ;;
    esac
    printf "%b\n" "${RED}HERDR_WORKDIR must be an absolute path without quotes or \$${RC}"
    exit 1
}

# Gemini CLI goes to a user-owned npm prefix so no sudo is needed.
installGemini() {
    aiNeedNpm
    if command_exists npm; then
        case "$(npm config get prefix)" in
            "$HOME"/*) ;;
            *)
                rahulRun mkdir -p "$HOME/.npm-global"
                rahulRun npm config set prefix "$HOME/.npm-global"
                ;;
        esac
    fi
    installNpmGlobal "Gemini CLI" gemini @google/gemini-cli@latest
}

installAntigravityCli() {
    if command_exists agy; then
        printf "%b\n" "${GREEN}Antigravity CLI found, running 'agy update'${RC}"
        rahulRun agy update || printf "%b\n" "${YELLOW}agy update did not finish, keeping the installed version${RC}"
    else
        installViaScript "Antigravity CLI" agy https://antigravity.google/cli/install.sh bash
    fi
}

installHerdr() {
    if command_exists herdr; then
        printf "%b\n" "${GREEN}Herdr found: $(herdr --version 2>/dev/null || printf installed)${RC}"
        if ideYesNo "Run 'herdr update' now?" n; then
            rahulRun herdr update || printf "%b\n" "${YELLOW}Herdr update did not finish${RC}"
        fi
    else
        installViaScript Herdr herdr https://herdr.dev/install.sh sh
    fi
}

installAionUi() {
    if command_exists aionui || command_exists aion; then
        printf "%b\n" "${GREEN}AionUi is already on PATH${RC}"
    elif isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] optional AionUi installer (get.aionui.com) not run${RC}"
    elif ideYesNo "Install the AionUi headless runtime with its official installer?" y; then
        AI_TMP="$(mktemp)"
        if curl -fsSL -o "$AI_TMP" https://get.aionui.com && bash "$AI_TMP"; then
            printf "%b\n" "${GREEN}AionUi installed${RC}"
        else
            printf "%b\n" "${YELLOW}AionUi install did not finish. Desktop build: https://aionui.com/download/${RC}"
        fi
    fi
}

writeHerdrConfig() {
    config="$HERDR_CONFIG_DIR/config.toml"
    if [ -f "$config" ]; then
        printf "%b\n" "${CYAN}Keeping existing Herdr config $config${RC}"
    elif isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] would create $config${RC}"
    else
        mkdir -p "$HERDR_CONFIG_DIR"
        printf '%s\n' 'onboarding = false' '' '[update]' 'channel = "stable"' \
            'version_check = true' 'manifest_check = true' '' '[terminal]' \
            'new_cwd = "follow"' '' '[session]' 'resume_agents_on_restore = true' >"$config"
        printf "%b\n" "${GREEN}Created $config${RC}"
    fi
}

writeLauncher() {
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] would create $LAUNCHER (starts herdr in $HERDR_WORKDIR)${RC}"
        return 0
    fi
    mkdir -p "$HOME/.local/bin"
    printf '%s\n' '#!/bin/sh' 'set -e' "cd \"$HERDR_WORKDIR\"" 'exec herdr' >"$LAUNCHER"
    chmod +x "$LAUNCHER"
    printf "%b\n" "${GREEN}Created launcher: herdr-workspace${RC}"
}

# installIntegration AGENT: only for agents that are installed.
installIntegration() {
    if ! command_exists "$1"; then
        printf "%b\n" "${YELLOW}Skipping $1 integration: '$1' not on PATH${RC}"
    elif rahulRun herdr integration install "$1"; then
        printf "%b\n" "${GREEN}Herdr integration installed: $1${RC}"
    else
        printf "%b\n" "${YELLOW}Could not install the $1 integration${RC}"
    fi
}

installIntegrations() {
    isDryRun || mkdir -p "$HOME/.pi/agent/extensions" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" \
        "${CODEX_HOME:-$HOME/.codex}" "${XDG_CONFIG_HOME:-$HOME/.config}/opencode/plugins" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/kilo/plugin" "$HOME/.hermes/plugins"
    for agent in pi claude codex opencode kilo hermes; do
        installIntegration "$agent"
    done
    if ! isDryRun; then
        herdr integration status 2>&1 | sed 's/^/  /' || true
        herdr server update-agent-manifests >/dev/null 2>&1 || true
    fi
}

installSkill() {
    command_exists npx || return 0
    if ideYesNo "Install or update the global Herdr agent skill with npx?" y; then
        rahulRun npx --yes skills add ogulcancelik/herdr --skill herdr -g ||
            printf "%b\n" "${YELLOW}Skill install failed. Retry: npx skills add ogulcancelik/herdr --skill herdr -g${RC}"
    fi
}

chooseWorkdir
installHerdr
installGemini
installAntigravityCli
installAionUi
writeHerdrConfig
writeLauncher
isDryRun || command_exists herdr || {
    printf "%b\n" "${RED}'herdr' is not on PATH. Open a new shell and run this again.${RC}"
    exit 1
}
installIntegrations
installSkill

printf "%b\n" "${GREEN}Herdr runtime ready. Start: herdr-workspace (in $HERDR_WORKDIR). Detach: Ctrl+b then q. Stop: herdr server stop${RC}"
for tool in codex claude pi opencode kilo agy gemini qwen aion aionui; do
    if command_exists "$tool"; then
        printf "%b\n" "${GREEN}  found   $tool${RC}"
    else
        printf "%b\n" "${YELLOW}  missing $tool${RC}"
    fi
done
