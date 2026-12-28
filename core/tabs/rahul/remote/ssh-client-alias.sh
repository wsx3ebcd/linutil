#!/bin/sh -e

. ../../common-script.sh
. ../rahul-common.sh

# Adds an OpenSSH client alias (and an optional Tailscale alias) for one
# destination to ~/.ssh/config, inside a managed block, and makes sure a
# passphrase-protected Ed25519 key exists. Defaults for the prompts come from
# ~/.config/rahul/ssh.env (see ssh.env.example). Private keys never leave this
# machine; the public key is only printed.

SSH_ENV_FILE="${RAHUL_SSH_ENV:-$HOME/.config/rahul/ssh.env}"
SSH_DIR="$HOME/.ssh"
SSH_CONFIG="$SSH_DIR/config"
LOCAL_USER=$(id -un)
LOCAL_UID=$(id -u)
WORK_DIR=""

fail() {
    printf "%b\n" "${RED}$*${RC}" >&2
    exit 1
}

loadEnv() {
    if [ -r "$SSH_ENV_FILE" ]; then
        printf "%b\n" "${CYAN}Using defaults from $SSH_ENV_FILE${RC}"
        # shellcheck disable=SC1090
        . "$SSH_ENV_FILE"
    fi
    SSH_REMOTE_USER="${SSH_REMOTE_USER:-$LOCAL_USER}"
    SSH_KEY_FILE="${SSH_KEY_FILE:-$SSH_DIR/id_ed25519_homelab}"
    SSH_TS_SUFFIX="${SSH_TS_SUFFIX:--ts}"
}

# ask VAR "Prompt" DEFAULT: read a line into VAR, Enter keeps DEFAULT.
ask() {
    if [ -n "$3" ]; then
        printf "%s [%s]: " "$2" "$3"
    else
        printf "%s: " "$2"
    fi
    reply=""
    # reply is read by the eval below
    # shellcheck disable=SC2034
    IFS= read -r reply || reply=""
    # eval only gets internal variable names from this script, never user input.
    eval "$1=\${reply:-\$3}"
}

validHost() {
    case "$1" in
        '' | -* | *[!A-Za-z0-9._:-]*) return 1 ;;
    esac
}

installSSHClient() {
    if command_exists ssh ssh-keygen; then
        printf "%b\n" "${GREEN}OpenSSH client already installed${RC}"
        return 0
    fi
    printf "%b\n" "${YELLOW}Installing the OpenSSH client${RC}"
    case "$PACKAGER" in
        pacman) rahulRun "$ESCALATION_TOOL" "$PACKAGER" -S --needed --noconfirm openssh ;;
        apt-get | nala)
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" update
            rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y openssh-client
            ;;
        dnf | yum) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y openssh-clients ;;
        zypper | eopkg) rahulRun "$ESCALATION_TOOL" "$PACKAGER" install -y openssh ;;
        apk) rahulRun "$ESCALATION_TOOL" "$PACKAGER" add openssh-client ;;
        xbps-install) rahulRun "$ESCALATION_TOOL" "$PACKAGER" -Sy openssh ;;
        *) fail "Unsupported package manager: $PACKAGER" ;;
    esac
}

promptDetails() {
    ask DESTINATION "Destination alias (short name for ssh)" "${SSH_DEST_NAME:-}"
    case "$DESTINATION" in
        '' | -* | *[!A-Za-z0-9_-]*) fail "Use letters, numbers, hyphens or underscores for the alias." ;;
    esac
    LAN_ALIAS="$DESTINATION"
    TS_ALIAS="$DESTINATION$SSH_TS_SUFFIX"

    ask LAN_HOST "Verified LAN hostname or IP" "${SSH_LAN_HOST:-}"
    validHost "$LAN_HOST" || fail "Enter a LAN hostname or an unbracketed IP address."

    ask TS_HOST "Full Tailscale MagicDNS name (blank = LAN only)" "${SSH_TS_HOST:-}"
    case "$TS_HOST" in
        '') ;;
        *[!A-Za-z0-9.-]* | -* | .*) fail "Enter the full MagicDNS name shown by Tailscale." ;;
        *.*.ts.net) ;;
        *) fail "The MagicDNS name must end in .ts.net." ;;
    esac

    ask SSH_USER "Destination login user" "$SSH_REMOTE_USER"
    case "$SSH_USER" in
        '' | -* | *[!A-Za-z0-9_.-]*) fail "Enter a valid destination login user." ;;
    esac

    ask SSH_PORT_IN "Verified OpenSSH port of the destination" "${SSH_PORT:-}"
    case "$SSH_PORT_IN" in
        '' | *[!0-9]*) fail "The port must be a number from 1 to 65535." ;;
    esac
    [ "${#SSH_PORT_IN}" -le 5 ] && [ "$SSH_PORT_IN" -ge 1 ] && [ "$SSH_PORT_IN" -le 65535 ] ||
        fail "The port must be a number from 1 to 65535."
    SSH_PORT_IN=$((SSH_PORT_IN + 0))

    ask HOST_KEY_ALIAS "Shared known_hosts name (blank = pin each path separately)" "${SSH_HOST_KEY_ALIAS:-}"
    if [ -n "$HOST_KEY_ALIAS" ]; then
        validHost "$HOST_KEY_ALIAS" || fail "Enter a valid host-key name or IP."
    fi

    ask KEY_FILE "Local Ed25519 key path" "$SSH_KEY_FILE"
    case "$KEY_FILE" in
        \~/*) KEY_FILE="$HOME/${KEY_FILE#??}" ;;
    esac
    case "$KEY_FILE" in
        *[!A-Za-z0-9._/-]*) fail "Use a key path without spaces or special characters." ;;
        /*) ;;
        *) fail "Use an absolute key path or one starting with ~/." ;;
    esac
}

confirmPlan() {
    printf "\n%b\n" "${CYAN}Planned changes${RC}"
    printf "  %s -> %s:%s (user %s)\n" "$LAN_ALIAS" "$LAN_HOST" "$SSH_PORT_IN" "$SSH_USER"
    [ -z "$TS_HOST" ] || printf "  %s -> %s:%s\n" "$TS_ALIAS" "$TS_HOST" "$SSH_PORT_IN"
    if [ -n "$HOST_KEY_ALIAS" ]; then
        printf "  Shared host-key alias: %s\n" "$HOST_KEY_ALIAS"
    else
        printf "  Host keys are pinned per alias\n"
    fi
    if [ -f "$KEY_FILE" ]; then
        printf "  Reuse and verify key %s (empty passphrase is rejected)\n" "$KEY_FILE"
    else
        printf "  Create a passphrase-protected Ed25519 key at %s\n" "$KEY_FILE"
    fi
    printf "  Update only this destination's managed block in %s\n" "$SSH_CONFIG"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] nothing was changed${RC}"
        exit 0
    fi
    printf "Type APPLY to continue: "
    answer=""
    readMenuChoice answer || exit 0
    [ "$answer" = APPLY ] || {
        printf "%b\n" "${YELLOW}No changes applied.${RC}"
        exit 0
    }
}

# removeManagedBlock FILE BEGIN END: print FILE without the block. Fails on an
# incomplete or duplicated block so a rerun cannot drop unrelated lines.
removeManagedBlock() {
    awk -v begin="$2" -v end="$3" '
        $0 == begin { if (skip || found) exit 1; found = skip = 1; next }
        $0 == end { if (!skip) exit 1; skip = 0; next }
        skip && /^# (BEGIN|END) linutil / { exit 1 }
        !skip { print }
        END { if (skip) exit 1 }
    ' "$1"
}

writeAlias() {
    printf 'Host %s\n' "$1"
    printf '    HostName %s\n' "$2"
    printf '    User %s\n' "$SSH_USER"
    printf '    Port %s\n' "$SSH_PORT_IN"
    printf '    IdentityFile %s\n' "$KEY_FILE"
    printf '    IdentitiesOnly yes\n'
    printf '    StrictHostKeyChecking yes\n'
    printf '    ForwardAgent no\n'
    printf '    ProxyCommand none\n'
    printf '    CanonicalizeHostname no\n'
    printf '    ServerAliveInterval 30\n'
    printf '    ServerAliveCountMax 3\n'
    [ -z "$HOST_KEY_ALIAS" ] || printf '    HostKeyAlias %s\n' "$HOST_KEY_ALIAS"
}

# validateAlias ALIAS HOST: ask ssh what it would really use.
validateAlias() {
    ssh -GT -F "$WORK_DIR/config" "$1" >"$WORK_DIR/effective" ||
        fail "OpenSSH cannot parse the proposed configuration for $1."
    awk -v host="$2" -v login="$SSH_USER" -v port="$SSH_PORT_IN" -v identity="$KEY_FILE" \
        -v key_alias="$HOST_KEY_ALIAS" '
        $1 == "hostname" && tolower($2) == tolower(host) { h = 1 }
        $1 == "user" && $2 == login { u = 1 }
        $1 == "port" && $2 == port { p = 1 }
        $1 == "identityfile" && $2 == identity { i = 1 }
        $1 == "identitiesonly" && $2 == "yes" { o = 1 }
        $1 == "stricthostkeychecking" && ($2 == "yes" || $2 == "true") { s = 1 }
        $1 == "forwardagent" && ($2 == "no" || $2 == "false") { f = 1 }
        $1 == "hostkeyalias" { ka = $2 }
        ($1 == "proxycommand" || $1 == "proxyjump") && $2 != "none" { px = 1 }
        END { exit !(h && u && p && i && o && s && f && !px && ka == key_alias) }
    ' "$WORK_DIR/effective" || fail "The effective SSH settings for $1 differ from the request (another config may override them)."
}

stageConfig() {
    if [ -L "$SSH_CONFIG" ] || { [ -e "$SSH_CONFIG" ] && [ ! -f "$SSH_CONFIG" ]; }; then
        fail "$SSH_CONFIG must be a regular file."
    fi
    CONFIG_EXISTS=no
    if [ -f "$SSH_CONFIG" ]; then
        CONFIG_EXISTS=yes
        [ "$(stat -Lc '%u' -- "$SSH_CONFIG")" = "$LOCAL_UID" ] || fail "$SSH_CONFIG must be owned by $LOCAL_USER."
        cat -- "$SSH_CONFIG" >"$WORK_DIR/original"
    else
        : >"$WORK_DIR/original"
    fi

    BEGIN_MARKER="# BEGIN linutil ssh alias: $DESTINATION"
    END_MARKER="# END linutil ssh alias: $DESTINATION"
    removeManagedBlock "$WORK_DIR/original" "$BEGIN_MARKER" "$END_MARKER" >"$WORK_DIR/remainder" ||
        fail "The managed block for $DESTINATION is incomplete or duplicated. Review $SSH_CONFIG."

    # Host entries outside our block belong to their owner.
    awk -v lan="$LAN_ALIAS" -v remote="${TS_HOST:+$TS_ALIAS}" '
        /^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]=]/ {
            sub(/^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]=]+/, "")
            n = split($0, names, /[[:space:]]+/)
            for (i = 1; i <= n; i++) {
                if (names[i] ~ /^#/) break
                gsub(/"/, "", names[i])
                if (tolower(names[i]) == tolower(lan) ||
                    (remote != "" && tolower(names[i]) == tolower(remote))) exit 1
            }
        }
    ' "$WORK_DIR/remainder" ||
        fail "A Host entry with this alias already exists outside the managed block. Pick another alias."

    {
        printf '%s\n' "$BEGIN_MARKER"
        writeAlias "$LAN_ALIAS" "$LAN_HOST"
        [ -z "$TS_HOST" ] || writeAlias "$TS_ALIAS" "$TS_HOST"
        # Global directives of the original file must still apply to all hosts.
        printf '%s\n' 'Host *' "$END_MARKER"
        cat -- "$WORK_DIR/remainder"
    } >"$WORK_DIR/config"

    validateAlias "$LAN_ALIAS" "$LAN_HOST"
    [ -z "$TS_HOST" ] || validateAlias "$TS_ALIAS" "$TS_HOST"
}

requirePassphrase() {
    if ssh-keygen -y -P '' -f "$1" >/dev/null 2>&1; then
        fail "The key has an empty passphrase. Use a passphrase-protected key."
    fi
}

readPublicKey() {
    PUBLIC_KEY=$(awk 'NR == 1 && $1 == "ssh-ed25519" && NF >= 2 { print $1, $2 }' "$WORK_DIR/public-key")
    [ -n "$PUBLIC_KEY" ] || fail "Select an Ed25519 key."
}

verifyLocalKey() {
    [ "$(stat -Lc '%u' -- "$1")" = "$LOCAL_UID" ] || fail "The key must be owned by $LOCAL_USER."
    case "$(stat -Lc '%a' -- "$1")" in
        400 | 600) ;;
        *) fail "The private key must have mode 600 or 400." ;;
    esac
    requirePassphrase "$1"
    printf "%b\n" "${CYAN}Unlock the key once to verify it${RC}"
    ssh-keygen -y -f "$1" >"$WORK_DIR/public-key" || fail "OpenSSH cannot read the private key."
    readPublicKey
}

ensureKey() {
    if [ -f "$KEY_FILE" ]; then
        verifyLocalKey "$KEY_FILE"
        if [ -e "$KEY_FILE.pub" ] || [ -L "$KEY_FILE.pub" ]; then
            [ -f "$KEY_FILE.pub" ] &&
                [ "$(awk 'NR == 1 { print $1, $2 }' "$KEY_FILE.pub")" = "$PUBLIC_KEY" ] ||
                fail "$KEY_FILE.pub does not match the private key."
        fi
        return 0
    fi
    [ ! -e "$KEY_FILE" ] && [ ! -L "$KEY_FILE" ] && [ ! -e "$KEY_FILE.pub" ] && [ ! -L "$KEY_FILE.pub" ] ||
        fail "The key path is already in use."
    [ "$(dirname -- "$KEY_FILE")" = "$SSH_DIR" ] || fail "A new key must be created directly under $SSH_DIR."

    printf "Generate a new passphrase-protected Ed25519 key at %s? [y/N] " "$KEY_FILE"
    create=""
    readMenuChoice create || create=""
    case "$create" in
        y | Y | yes | YES) ;;
        *) fail "Key creation cancelled." ;;
    esac
    ssh-keygen -q -t ed25519 -f "$WORK_DIR/key" -C "$LOCAL_USER@$(uname -n)"
    requirePassphrase "$WORK_DIR/key"
    cp -- "$WORK_DIR/key.pub" "$WORK_DIR/public-key"
    readPublicKey
    # ln refuses to replace a key that appeared during the prompt.
    ln -T -- "$WORK_DIR/key.pub" "$KEY_FILE.pub" || fail "Cannot create $KEY_FILE.pub."
    ln -T -- "$WORK_DIR/key" "$KEY_FILE" || fail "Cannot create $KEY_FILE."
}

cleanup() {
    [ -n "$WORK_DIR" ] || return 0
    # Drop a public key published without its private key.
    if [ "$WORK_DIR/key.pub" -ef "$KEY_FILE.pub" ] && ! [ "$WORK_DIR/key" -ef "$KEY_FILE" ]; then
        rm -f -- "$KEY_FILE.pub"
    fi
    rm -rf -- "$WORK_DIR"
    WORK_DIR=""
}

installConfig() {
    [ ! -L "$SSH_CONFIG" ] || fail "$SSH_CONFIG changed during setup. Run again."
    if [ "$CONFIG_EXISTS" = yes ]; then
        { [ -f "$SSH_CONFIG" ] && cmp -s "$WORK_DIR/original" "$SSH_CONFIG"; } ||
            fail "$SSH_CONFIG changed during setup. Run again."
    elif [ -e "$SSH_CONFIG" ]; then
        fail "$SSH_CONFIG appeared during setup. Run again."
    fi
    mv -fT -- "$WORK_DIR/config" "$SSH_CONFIG"
}

# Optional shell shortcut, e.g. alias myserver='ssh myserver'.
shellShortcut() (
    printf "Add a shell shortcut for %s? [y/N] " "$LAN_ALIAS"
    yn=""
    readMenuChoice yn || return 0
    case "$yn" in
        y | Y | yes | YES) ;;
        *) return 0 ;;
    esac
    ask NAME "Shortcut name" "$LAN_ALIAS"
    case "$NAME" in
        '' | -* | *[!A-Za-z0-9_-]*) fail "Use letters, numbers, hyphens or underscores." ;;
    esac
    case "${SHELL##*/}" in
        zsh) RC_FILE="$HOME/.zshrc" ;;
        bash) RC_FILE="$HOME/.bashrc" ;;
        *) RC_FILE="$HOME/.profile" ;;
    esac
    if [ -L "$RC_FILE" ] || { [ -e "$RC_FILE" ] && [ ! -f "$RC_FILE" ]; }; then
        fail "Manage the shortcut through the existing source of $RC_FILE."
    fi
    RC_TMP=$(mktemp "$RC_FILE.linutil-ssh.XXXXXX")
    trap 'rm -f -- "$RC_TMP"' 0
    begin="# BEGIN linutil ssh shell alias: $NAME"
    end="# END linutil ssh shell alias: $NAME"
    if [ -f "$RC_FILE" ]; then
        [ "$(stat -Lc '%u' -- "$RC_FILE")" = "$LOCAL_UID" ] || fail "$RC_FILE must be owned by $LOCAL_USER."
        removeManagedBlock "$RC_FILE" "$begin" "$end" >"$RC_TMP" ||
            fail "The shortcut block in $RC_FILE is incomplete or duplicated."
        chmod "$(stat -c '%a' -- "$RC_FILE")" "$RC_TMP"
    fi
    printf "%s\nalias %s='ssh %s'\n%s\n" "$begin" "$NAME" "$LAN_ALIAS" "$end" >>"$RC_TMP"
    mv -fT -- "$RC_TMP" "$RC_FILE"
    printf "%b\n" "${GREEN}Shortcut added to $RC_FILE. Open a new shell to use $NAME.${RC}"
)

testLogin() {
    printf "Test a fresh public-key login on %s now? [y/N] " "$1"
    yn=""
    readMenuChoice yn || return 0
    case "$yn" in
        y | Y | yes | YES)
            ssh -n -S none -o PreferredAuthentications=publickey -o ConnectTimeout=8 "$1" hostname || {
                printf "%b\n" "${RED}Login to $1 failed. Check host key, route, port and authorized key.${RC}" >&2
                return 1
            }
            ;;
    esac
}

main() {
    [ "$LOCAL_UID" -ne 0 ] || fail "Run as the local account that will use the key, not as root."
    [ -t 0 ] || fail "Run in a terminal so you can answer the questions."
    loadEnv
    promptDetails
    confirmPlan
    installSSHClient
    umask 077
    mkdir -p -- "$SSH_DIR"
    [ "$(stat -Lc '%u' -- "$SSH_DIR")" = "$LOCAL_UID" ] || fail "$SSH_DIR must be owned by $LOCAL_USER."
    chmod 700 -- "$SSH_DIR"

    WORK_DIR="$SSH_DIR/.linutil-ssh-alias.lock"
    mkdir -- "$WORK_DIR" || fail "Another run may be active. Review $WORK_DIR."
    trap cleanup 0
    trap 'exit 1' HUP INT TERM
    stageConfig
    ensureKey
    installConfig

    printf "%b\n" "${GREEN}SSH alias ready: $LAN_ALIAS${RC}"
    [ -z "$TS_HOST" ] || printf "%b\n" "${GREEN}SSH alias ready: $TS_ALIAS${RC}"
    printf "Authorize this public key on the destination only:\n%s\n" "$PUBLIC_KEY"
    ssh-keygen -lf "$WORK_DIR/public-key"
    printf "Verify the server host key on its console or another trusted path before trusting it.\n"
    shellShortcut
    cleanup
    trap - 0 HUP INT TERM
    failed=0
    testLogin "$LAN_ALIAS" || failed=1
    [ -z "$TS_HOST" ] || testLogin "$TS_ALIAS" || failed=1
    exit "$failed"
}

checkEnv --no-aur
main
