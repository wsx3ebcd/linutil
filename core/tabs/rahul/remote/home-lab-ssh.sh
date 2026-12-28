#!/bin/sh -e

. ../../common-script.sh
. ../rahul-common.sh

# Wizard for one home-lab machine: read-only audit first, then run the client
# step (ssh-client-alias.sh), the server step (secure-ssh.sh), or both. It
# configures only the machine it runs on. Server and client steps keep their
# own confirmations; this script changes nothing itself.

fail() {
    printf "%b\n" "${RED}$*${RC}" >&2
    exit 1
}

auditClient() {
    printf "\n%b\n" "${CYAN}OpenSSH client and keys${RC}"
    printf 'Local user: %s\n' "$(id -un)"
    if command_exists ssh; then
        ssh -V 2>&1 || :
    else
        printf 'OpenSSH client: not installed\n'
    fi
    if command_exists ssh-keygen; then
        found=no
        for key in "$HOME"/.ssh/*.pub; do
            [ -f "$key" ] || continue
            found=yes
            printf '%s: ' "${key##*/}"
            ssh-keygen -lf "$key" || :
        done
        [ "$found" = yes ] || printf 'No public key files found.\n'
    fi
    if [ -e "$HOME/.ssh/config" ]; then
        ls -ld "$HOME/.ssh" "$HOME/.ssh/config" || :
    else
        printf 'SSH client config: not present\n'
    fi
    printf "\n%b\n" "${CYAN}Tailscale${RC}"
    if command_exists tailscale; then
        tailscale status 2>&1 || :
    else
        printf 'Tailscale: not installed\n'
    fi
}

auditUsers() {
    printf "\n%b\n" "${CYAN}Sessions and interactive local accounts${RC}"
    ! command_exists who || who || :
    uid_min=$(awk '$1 == "UID_MIN" {print $2; exit}' /etc/login.defs 2>/dev/null)
    accounts=$(getent passwd 2>/dev/null || cat /etc/passwd)
    printf '%s\n' "$accounts" |
        awk -F: -v min="${uid_min:-1000}" '$3 >= min && $7 !~ /(nologin|false)$/ {printf "  %s (UID %s, home %s)\n", $1, $3, $6}'
}

auditMachine() {
    printf "%b\n" "${CYAN}Step 1: read-only audit of this machine${RC}"
    printf "It may ask for sudo to inspect the SSH server.\n\n"
    sh ./secure-ssh.sh --audit || printf "%b\n" "${YELLOW}The server audit had an error. Review it before choosing server setup.${RC}"
    auditClient
    auditUsers
    printf "\n%b\n" "Check the host firewall separately before opening or changing the SSH port."
}

askMode() {
    printf "\n%b\n" "${CYAN}Step 2: what should this machine do?${RC}"
    printf "  c) SSH client (aliases and key)\n"
    printf "  s) SSH server (key-only hardening)\n"
    printf "  b) Client and server (default)\n"
    printf "  a) Stop after the audit\n"
    printf "Choice [b]: "
    MODE=""
    readMenuChoice MODE || exit 0
    case "${MODE:-b}" in
        c | C) MODE=client ;;
        s | S) MODE=server ;;
        b | B) MODE=both ;;
        a | A) MODE=audit ;;
        *) invalidChoice ;;
    esac
}

runClient() {
    while :; do
        printf "\n%b\n" "${CYAN}Client SSH setup${RC}"
        sh ./ssh-client-alias.sh || fail "Client setup did not complete."
        printf "The client step never copies a private key. Authorize the printed public key on the destination through a trusted path.\n"
        printf "Configure another destination? [y/N]: "
        again=""
        readMenuChoice again || return 0
        case "$again" in
            y | Y | yes | YES) ;;
            *) return 0 ;;
        esac
    done
}

runServer() {
    printf "\n%b\n" "${CYAN}Server SSH setup${RC}"
    printf "This hardens only this machine, keeps the current SSH port, and needs a verified fresh key login, sudo and a typed APPLY.\n"
    printf "Run it from a verified OpenSSH session after the client key is authorized, with a recovery console open.\n"
    if [ -z "${SSH_CONNECTION:-}" ]; then
        printf "This terminal has no SSH_CONNECTION. Continue and enter details from a separate verified session? [y/N]: "
        go=""
        readMenuChoice go || return 0
        case "$go" in
            y | Y | yes | YES) ;;
            *)
                printf "Server step skipped. Nothing was changed.\n"
                return 0
                ;;
        esac
    fi
    sh ./secure-ssh.sh --configure
}

[ -t 0 ] || fail "Run in a terminal so you can answer the setup questions."
checkEnv --no-aur
printf "%b\n" "${CYAN}Home lab SSH: audits and configures only this machine. Run it on each device.${RC}"
auditMachine
askMode
case "$MODE" in
    audit) printf "\nAudit complete. Nothing was changed.\n" ;;
    client) runClient ;;
    server) runServer ;;
    both)
        runClient
        runServer
        ;;
esac
