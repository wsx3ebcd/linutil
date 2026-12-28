#!/bin/sh -e

# Create an Ed25519 key for GitHub, point ~/.ssh/config at it and check the
# connection. The private key never leaves ~/.ssh and is never printed; only
# the public key is shown so you can paste it into GitHub.

. ../../common-script.sh
. ../rahul-common.sh

BEGIN_MARKER="# BEGIN rahul github ssh"
END_MARKER="# END rahul github ssh"
SSH_DIR="$HOME/.ssh"
SSH_CONFIG="$SSH_DIR/config"

# ask VAR PROMPT: keep asking until the answer is not empty.
ask() {
    while :; do
        printf "%b" "${CYAN}$2: ${RC}"
        readMenuChoice "$1" || exit 1
        # eval only gets internal variable names from this script, never user input.
        eval "[ -n \"\$$1\" ]" && return 0
        printf "%b\n" "${YELLOW}A value is required${RC}"
    done
}

askDetails() {
    ask GIT_NAME "Git name (for commits and the key title)"
    ask GIT_EMAIL "Git email (for commits and the key comment)"
    printf "%b" "${CYAN}Device name for the key title [$(uname -n)]: ${RC}"
    readMenuChoice DEVICE || exit 1
    DEVICE="${DEVICE:-$(uname -n)}"

    title=$(printf "%s-%s" "$GIT_NAME" "$DEVICE" | tr -cs 'A-Za-z0-9._-' '_' | sed 's/^_*//; s/_*$//')
    KEY_FILE="$SSH_DIR/github_${title}_ed25519"
    KEY_TITLE="$GIT_NAME-$DEVICE"
}

installSshClient() {
    command_exists ssh-keygen && return 0
    printf "%b\n" "${YELLOW}Installing the OpenSSH client${RC}"
    case "$PACKAGER" in
        dnf) rahulRun "$ESCALATION_TOOL" dnf install -y openssh-clients ;;
        zypper) rahulRun "$ESCALATION_TOOL" zypper install -y openssh ;;
        apt-get|nala) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y openssh-client ;;
        pacman) rahulRun "$ESCALATION_TOOL" pacman -S --needed --noconfirm openssh ;;
        *)
            printf "%b\n" "${RED}Install the OpenSSH client first, then run this again${RC}"
            exit 1
            ;;
    esac
}

createKey() {
    if [ -f "$KEY_FILE" ]; then
        printf "%b\n" "${GREEN}Key $KEY_FILE already exists, reusing it${RC}"
        [ -f "$KEY_FILE.pub" ] || ssh-keygen -y -f "$KEY_FILE" >"$KEY_FILE.pub"
        return 0
    fi
    printf "%b\n" "${YELLOW}Creating $KEY_FILE (ssh-keygen asks for a passphrase)${RC}"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] ssh-keygen -t ed25519 -f $KEY_FILE${RC}"
        return 0
    fi
    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"
    ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$KEY_FILE"
}

# Replace our block in ~/.ssh/config, leave every other line as it is.
writeSshConfig() {
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] set Host github.com to use $KEY_FILE in $SSH_CONFIG${RC}"
        return 0
    fi
    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"
    touch "$SSH_CONFIG"
    tmp=$(mktemp "$SSH_DIR/config.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
        $0 == begin { skip = 1; next }
        $0 == end { skip = 0; next }
        skip != 1 { print }
    ' "$SSH_CONFIG" >"$tmp"
    {
        printf "%s\n" "$BEGIN_MARKER" "Host github.com" "    HostName github.com" "    User git"
        printf "    IdentityFile %s\n" "$KEY_FILE"
        printf "%s\n" "    IdentitiesOnly yes" "    AddKeysToAgent yes" "$END_MARKER"
    } >>"$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$SSH_CONFIG"
    printf "%b\n" "${GREEN}github.com now uses $KEY_FILE${RC}"
}

setGitIdentity() {
    command_exists git || return 0
    rahulRun git config --global user.name "$GIT_NAME"
    rahulRun git config --global user.email "$GIT_EMAIL"
}

showPublicKey() {
    printf "\n%b\n" "${CYAN}Add this public key at https://github.com/settings/keys${RC}"
    printf "%s\n" "Title: $KEY_TITLE"
    if [ -f "$KEY_FILE.pub" ]; then
        cat "$KEY_FILE.pub"
    fi
    printf "\n%b" "${YELLOW}Press Enter after you saved the key on GitHub... ${RC}"
    readMenuChoice _ignored || true
}

verifyGithub() {
    if isDryRun; then
        return 0
    fi
    printf "%b\n" "${CYAN}Checking the connection to GitHub${RC}"
    # GitHub answers "successfully authenticated" and exits 1 on success.
    if ssh -T git@github.com 2>&1 | grep -q "successfully authenticated"; then
        printf "%b\n" "${GREEN}Connected to GitHub over SSH${RC}"
    else
        printf "%b\n" "${RED}GitHub did not accept the key. Check that the public key above was saved, then run this again.${RC}"
        exit 1
    fi
}

checkEnv --no-aur
installSshClient
askDetails
createKey
writeSshConfig
setGitIdentity
showPublicKey
verifyGithub
