#!/bin/sh -e

. ../../common-script.sh
. ../rahul-common.sh

# Audit this machine's OpenSSH server and, after confirmation, install a
# key-only authentication drop-in with automatic rollback.
#
#   secure-ssh.sh             audit, then offer hardening
#   secure-ssh.sh --audit     audit only (no changes)
#   secure-ssh.sh --configure hardening only (used by home-lab-ssh.sh)
#
# Only the authentication baseline is written. The listening ports, host keys
# and every other effective setting must stay identical, or the change is
# rolled back. Nothing here touches firewalls or Tailscale.

SSHD_CONFIG=/etc/ssh/sshd_config
DROP_IN_DIR=/etc/ssh/sshd_config.d
HARDENING_CONFIG="$DROP_IN_DIR/00-linutil-homelab.conf"
LEGACY_CONFIG="$DROP_IN_DIR/00-hardening.conf"
MANAGED_HEADER='# Managed by linutil home lab SSH'
BASELINE='PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no'
BASELINE_PATTERN='^(pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|permitrootlogin|maxauthtries|logingracetime|x11forwarding|allowagentforwarding) '

fail() {
    printf "%b\n" "${RED}$*${RC}" >&2
    exit 1
}

asAdmin() {
    "$ESCALATION_TOOL" "$@"
}

findDaemon() {
    if [ -x /usr/sbin/sshd ]; then
        printf '%s\n' /usr/sbin/sshd
    else
        command -v sshd
    fi
}

effectiveConfig() {
    asAdmin "$SSHD" -T -f "$SSHD_CONFIG" "$@"
}

printAudit() {
    printf "%b\n" "${CYAN}OpenSSH server audit${RC}"
    printf 'Host: %s\n' "$(hostname)"
    if [ -r /etc/os-release ]; then
        awk -F= '$1 == "PRETTY_NAME" {print "OS: " $2}' /etc/os-release
    fi
    if command_exists ip; then
        ip -br address || :
    fi
    if command_exists ss; then
        printf '\nActive TCP listeners:\n'
        ss -lnt || :
    fi
    if command_exists tailscale; then
        printf '\nTailscale addresses:\n'
        tailscale ip || :
    fi
    [ -z "$SSHD" ] || "$SSHD" -V 2>&1 || :
    if command_exists ssh-keygen; then
        printf '\nHost public-key fingerprints:\n'
        for key in /etc/ssh/ssh_host_*.pub; do
            [ -f "$key" ] || continue
            ssh-keygen -lf "$key" || :
        done
    fi
}

printLoginHelp() {
    cat <<'TEXT'

Verify the host-key fingerprint on the console or another trusted path. Use a
passphrase-protected Ed25519 key on the admin client and install only its
public key on the server account (mode 0700 for ~/.ssh, 0600 for
authorized_keys). From each access path, open a fresh session with
  ssh -S none -o PreferredAuthentications=publickey <alias>
and check the login and sudo. Keep the current session and a recovery console
open.
TEXT
}

# readSessionContext NAME: ask for SSH_CONNECTION of a verified session and
# print the sshd -C match string. Enter takes $SSH_CONNECTION of this session.
readSessionContext() {
    if [ -n "${SSH_CONNECTION:-}" ]; then
        printf "SSH_CONNECTION of the verified %s session [this session: %s]: " "$1" "$SSH_CONNECTION" >&2
    else
        printf "Paste SSH_CONNECTION of the verified %s session: " "$1" >&2
    fi
    line=""
    readMenuChoice line || return 1
    line="${line:-${SSH_CONNECTION:-}}"
    # shellcheck disable=SC2086 # split into the four fields on purpose
    set -- $line
    [ "$#" -eq 4 ] || return 1
    case "$1$3" in *[!0-9a-fA-F:.]*) return 1 ;; esac
    for port in "$2" "$4"; do
        case "$port" in '' | *[!0-9]*) return 1 ;; esac
        [ "$port" -gt 0 ] && [ "$port" -le 65535 ] || return 1
    done
    printf 'user=%s,host=%s,addr=%s,laddr=%s,lport=%s\n' "$ADMIN_USER" "$1" "$1" "$3" "$4"
}

confirmSessionPort() {
    port=$(printf '%s\n' "$2" | sed -n 's/.*lport=\([0-9][0-9]*\).*/\1/p')
    [ -n "$port" ] || fail "Cannot read the $1 SSH port."
    ports=$(effectiveConfig -C "$2" | awk '$1 == "port" {print $2}' | sort -nu | tr '\n' ' ') ||
        fail "Cannot read the effective settings for the $1 session."
    case " $ports " in
        *" $port "*) ;;
        *) fail "Port $port of the $1 session is not an effective OpenSSH listener. Check socket activation or port forwarding." ;;
    esac
    printf "Verified %s session uses TCP port %s (effective listener ports: %s).\n" "$1" "$port" "$ports"
    printf "Enter %s to confirm this port: " "$port"
    typed=""
    readMenuChoice typed || exit 0
    [ "$typed" = "$port" ] || {
        printf "%b\n" "${YELLOW}No changes applied.${RC}"
        exit 0
    }
}

# verifyEffective BEFORE AFTER NAME: baseline present, nothing else changed.
verifyEffective() {
    printf '%s\n' "$BASELINE" | tr '[:upper:]' '[:lower:]' | while IFS= read -r setting; do
        printf '%s\n' "$2" | grep -Fxq -- "$setting" || {
            printf 'Setting not effective (%s): %s\n' "$3" "$setting" >&2
            exit 1
        }
    done || return 1
    old=$(printf '%s\n' "$1" | sed -E "/$BASELINE_PATTERN/d")
    new=$(printf '%s\n' "$2" | sed -E "/$BASELINE_PATTERN/d")
    [ "$old" = "$new" ] || {
        printf 'The change alters unrelated settings (%s).\n' "$3" >&2
        return 1
    }
}

verifyRootPolicy() {
    effectiveConfig -C "user=root,${1#*,}" | grep -Fxq 'permitrootlogin no' ||
        fail "A Match rule still permits root login on the $2 path."
}

selectReloadService() {
    command_exists systemctl || fail "Automatic apply needs an active, reloadable systemd OpenSSH service."
    SERVICE=""
    for unit in ssh.service sshd.service; do
        if systemctl is-active --quiet "$unit"; then
            id=$(systemctl show --property=Id --value "$unit")
            [ -n "$id" ] || fail "Cannot identify the service for $unit."
            [ -z "$SERVICE" ] || [ "$SERVICE" = "$id" ] || fail "Several OpenSSH services are active. Use a host-specific procedure."
            SERVICE=$id
        fi
    done
    [ -n "$SERVICE" ] && [ "$(systemctl show --property=CanReload --value "$SERVICE")" = yes ] ||
        fail "No active, reloadable OpenSSH service found. Check the service or socket manually."
    if systemctl show --property=ExecStart --value "$SERVICE" | grep -Eq '[[:space:]]-[fo46p]'; then
        fail "The SSH service has command-line overrides. Validate the running configuration manually."
    fi
}

priorDropInIntact() {
    asAdmin test ! -L "$HARDENING_CONFIG" || return 1
    if [ "$HAD_CONFIG" = yes ]; then
        asAdmin cmp -s -- "$HARDENING_CONFIG" "$BACKUP_DIR/previous.conf"
    else
        asAdmin test ! -e "$HARDENING_CONFIG"
    fi
}

restoreConfig() {
    if asAdmin test -L "$HARDENING_CONFIG" || ! asAdmin cmp -s -- "$HARDENING_CONFIG" "$BACKUP_DIR/proposed.conf"; then
        if [ "$RELOAD_ATTEMPTED" = no ] && priorDropInIntact; then
            return 0
        fi
        printf 'The drop-in changed during rollout. Recovery files: %s\n' "$BACKUP_DIR" >&2
        return 1
    fi
    if [ "$HAD_CONFIG" = yes ]; then
        asAdmin cp -a -- "$BACKUP_DIR/previous.conf" "$LOCK_DIR/restore" &&
            asAdmin mv -fT -- "$LOCK_DIR/restore" "$HARDENING_CONFIG" || return 1
    else
        asAdmin rm -- "$HARDENING_CONFIG" || return 1
    fi
    if [ "$RELOAD_ATTEMPTED" = yes ]; then
        asAdmin "$SSHD" -t -f "$SSHD_CONFIG" && asAdmin systemctl reload "$SERVICE" || return 1
    fi
    printf "%b\n" "${YELLOW}Restored the previous OpenSSH configuration.${RC}" >&2
}

finishApply() {
    result=$1
    trap - 0 HUP INT TERM
    if [ "$INSTALLED" = yes ] && ! restoreConfig; then
        printf "%b\n" "${RED}Automatic recovery failed. Use the console and the backup in $BACKUP_DIR.${RC}" >&2
        result=1
    fi
    asAdmin rm -f -- "$LOCK_DIR/candidate" "$LOCK_DIR/restore" || result=1
    asAdmin rmdir -- "$LOCK_DIR" || result=1
    exit "$result"
}

checkPreconditions() {
    [ -d "$DROP_IN_DIR" ] || fail "No $DROP_IN_DIR directory. Review the Include setup manually."
    if asAdmin test -e "$LEGACY_CONFIG" || asAdmin test -L "$LEGACY_CONFIG"; then
        fail "Existing $LEGACY_CONFIG found. Review its listeners, host keys and overrides and migrate it manually."
    fi
    # The main file needs a global Include (before any Match block).
    # shellcheck disable=SC2016 # awk uses its own variables
    asAdmin awk 'tolower($1) == "match" {exit}
        tolower($1) == "include" {
            for (i = 2; i <= NF && $i !~ /^#/; i++)
                if ($i == "/etc/ssh/sshd_config.d/*.conf" || $i == "sshd_config.d/*.conf") found = 1
        }
        END {exit !found}' "$SSHD_CONFIG" ||
        fail "$SSHD_CONFIG needs a global Include for $DROP_IN_DIR."
    asAdmin test ! -L "$HARDENING_CONFIG" || fail "Resolve the symlink at $HARDENING_CONFIG manually."
    HAD_CONFIG=no
    if asAdmin test -e "$HARDENING_CONFIG"; then
        if ! asAdmin test -f "$HARDENING_CONFIG" || ! asAdmin grep -Fxq -- "$MANAGED_HEADER" "$HARDENING_CONFIG"; then
            fail "An unmanaged file already exists at $HARDENING_CONFIG."
        fi
        HAD_CONFIG=yes
    fi
}

applyBaseline() {
    selectReloadService
    LOCK_DIR="$DROP_IN_DIR/.linutil-homelab.lock"
    asAdmin mkdir -m 0700 -- "$LOCK_DIR" || fail "Cannot take $LOCK_DIR. Check for another rollout."
    INSTALLED=no
    RELOAD_ATTEMPTED=no
    trap 'finishApply "$?"' 0
    trap 'exit 1' HUP INT TERM

    checkPreconditions
    before_global=$(effectiveConfig) || fail "Cannot read the current SSH configuration."
    before_lan=$(effectiveConfig -C "$LAN_CONTEXT") || fail "Cannot read the current LAN session settings."
    if [ -n "$TAILNET_CONTEXT" ]; then
        before_tailnet=$(effectiveConfig -C "$TAILNET_CONTEXT") || fail "Cannot read the current Tailscale session settings."
    fi
    printf '%s\n' "$before_global" | grep -Fxq 'usedns yes' &&
        fail "UseDNS is active. Check hostname-dependent rules manually first."

    BACKUP_DIR=$(asAdmin mktemp -d "$DROP_IN_DIR/.linutil-homelab-backup.XXXXXXXX")
    if [ "$HAD_CONFIG" = yes ]; then
        asAdmin cp -a -- "$HARDENING_CONFIG" "$BACKUP_DIR/previous.conf"
    fi
    printf '%s\n%s\n' "$MANAGED_HEADER" "$BASELINE" | asAdmin tee "$BACKUP_DIR/proposed.conf" >/dev/null
    asAdmin install -m 0644 -- "$BACKUP_DIR/proposed.conf" "$LOCK_DIR/candidate"

    priorDropInIntact || fail "The drop-in changed during rollout."
    # Set the rollback flag before the atomic move so an interrupt is covered.
    INSTALLED=yes
    if ! asAdmin mv -fT -- "$LOCK_DIR/candidate" "$HARDENING_CONFIG"; then
        INSTALLED=no
        fail "Cannot install the drop-in."
    fi

    asAdmin "$SSHD" -t -f "$SSHD_CONFIG" || fail "The proposed configuration fails the syntax check."
    verifyEffective "$before_global" "$(effectiveConfig)" global || fail "Global validation failed."
    verifyEffective "$before_lan" "$(effectiveConfig -C "$LAN_CONTEXT")" LAN || fail "LAN validation failed."
    verifyRootPolicy "$LAN_CONTEXT" LAN
    if [ -n "$TAILNET_CONTEXT" ]; then
        verifyEffective "$before_tailnet" "$(effectiveConfig -C "$TAILNET_CONTEXT")" Tailscale ||
            fail "Tailscale validation failed."
        verifyRootPolicy "$TAILNET_CONTEXT" Tailscale
    fi

    asAdmin cmp -s -- "$HARDENING_CONFIG" "$BACKUP_DIR/proposed.conf" || fail "The drop-in changed before the reload."
    RELOAD_ATTEMPTED=yes
    if ! asAdmin systemctl reload "$SERVICE" || ! systemctl is-active --quiet "$SERVICE"; then
        fail "Reload of $SERVICE failed."
    fi
    INSTALLED=no

    printf "\n%b\n" "${GREEN}OpenSSH authentication policy applied to $SERVICE.${RC}"
    printf "Retest a fresh key login and sudo over each approved path before closing the recovery console.\n"
    if [ "$HAD_CONFIG" = yes ]; then
        printf "Previous drop-in: %s/previous.conf (restore, run sshd -t, reload %s).\n" "$BACKUP_DIR" "$SERVICE"
    else
        printf "To roll back: remove %s, run sshd -t, reload %s.\n" "$HARDENING_CONFIG" "$SERVICE"
    fi
}

askAdminUser() {
    printf "\nAdmin account to verify (Enter to stop after the audit): "
    ADMIN_USER=""
    readMenuChoice ADMIN_USER || exit 0
    [ -n "$ADMIN_USER" ] || exit 0
    case "$ADMIN_USER" in
        -* | *[!A-Za-z0-9_.-]*) fail "Enter an existing, named administrator account." ;;
    esac
    uid=$(id -u "$ADMIN_USER" 2>/dev/null) || fail "Account $ADMIN_USER not found."
    [ "$uid" -gt 0 ] || fail "Enter a non-root administrator account."
}

askAccessPaths() {
    printf "In a fresh login run: printf '%%s\\\\n' \"\$SSH_CONNECTION\"\n"
    LAN_CONTEXT=$(readSessionContext LAN) || fail "A valid, verified LAN session is required."
    confirmSessionPort LAN "$LAN_CONTEXT"
    printf "Is a verified OpenSSH login over the Tailscale interface also in use? [y/N]: "
    ts=""
    readMenuChoice ts || exit 0
    TAILNET_CONTEXT=""
    case "$ts" in
        y | Y | yes | YES)
            TAILNET_CONTEXT=$(readSessionContext Tailscale) || fail "A valid, verified Tailscale session is required."
            confirmSessionPort Tailscale "$TAILNET_CONTEXT"
            ;;
        '' | n | N | no | NO) ;;
        *) fail "Answer yes or no." ;;
    esac
}

# Appliances manage SSH themselves; do not fight them.
detectManagedHost() {
    if command_exists omv-salt || [ -f /etc/openmediavault/config.xml ]; then
        printf "\n%b\n" "${YELLOW}OpenMediaVault detected: change SSH in its web UI (named user, _ssh and sudo groups, public key).${RC}"
        exit 0
    fi
    if command_exists pveversion || [ -d /etc/pve ]; then
        printf "\n%b\n" "${YELLOW}Proxmox VE detected: use its own procedure and keep the root key access cluster peers need.${RC}"
        exit 0
    fi
    if [ -e "$LEGACY_CONFIG" ] || [ -L "$LEGACY_CONFIG" ]; then
        printf "\n%b\n" "${YELLOW}Review $LEGACY_CONFIG before applying the new baseline: back it up, plan the migration from a console, keep listeners, host keys and account access, and verify new keys on every path before revoking old ones.${RC}"
        exit 0
    fi
}

main() {
    MODE=full
    case "$#:${1:-}" in
        0:) ;;
        1:--audit) MODE=audit ;;
        1:--configure) MODE=configure ;;
        *) fail "Usage: secure-ssh.sh [--audit|--configure]" ;;
    esac

    SSHD=$(findDaemon) || SSHD=""
    [ "$MODE" = configure ] || printAudit
    if [ -n "$SSHD" ] && effective=$(effectiveConfig); then
        if [ "$MODE" != configure ]; then
            printf '\nEffective OpenSSH settings:\n'
            printf '%s\n' "$effective" |
                awk '$1 ~ /^(port|addressfamily|listenaddress|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|authorizedkeysfile|maxauthtries|logingracetime|x11forwarding|allowagentforwarding)$/'
        fi
    else
        [ "$MODE" != configure ] || fail "Cannot read the effective OpenSSH server configuration. Install the server and run the audit first."
        printf "\n%b\n" "${YELLOW}OpenSSH server or its effective settings are unavailable.${RC}"
    fi
    [ "$MODE" = configure ] || printLoginHelp
    detectManagedHost
    if [ "$MODE" = audit ] || [ -z "$SSHD" ] || [ -z "$effective" ]; then
        exit 0
    fi

    [ -t 0 ] || fail "Run in a terminal so you can confirm the account, port, access paths and apply."
    askAdminUser
    askAccessPaths
    printf "\n%s\n" "Baseline to install in $HARDENING_CONFIG:"
    printf '%s\n' "$BASELINE"
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] nothing was changed${RC}"
        exit 0
    fi
    printf "\nType APPLY after verifying fresh key logins and sudo, with a recovery console open: "
    confirmed=""
    readMenuChoice confirmed || exit 0
    [ "$confirmed" = APPLY ] || exit 0
    applyBaseline
}

# --audit only reads; --configure and the full run need privilege tooling.
checkEnv --no-aur
main "$@"
