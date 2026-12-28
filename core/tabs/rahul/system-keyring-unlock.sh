#!/bin/sh -e

# Run from this script's own folder so it also works by absolute path.
cd "$(dirname "$0")"
. ../common-script.sh
. ./rahul-common.sh

# Opens the login keyring at every login so apps get no unlock prompt.
# Why: on a passwordless setup the keyring daemon can be started by PAM or by an
# app before the session bus works. It then holds the control socket but never
# takes org.freedesktop.secrets, and every app times out or shows a prompt.
# The helper waits for the real daemon, stops a stuck one, activates it over
# D-Bus, then unlocks. The unit retries on failure. No secrets live in this repo:
# the helper keeps its own password file in ~/.local/share/keyrings (mode 600).

BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT="unlock-login-keyring.service"

writeHelper() {
    cat >"$BIN_DIR/unlock-login-keyring" <<'PYEOF'
#!/usr/bin/env python3
"""Unlock the login keyring without a password dialog.

The Secret Service default alias points to the login keyring. Keeping the
default alias on this collection avoids prompting for a separate, locked
Default Keyring during desktop startup.
"""

import os
import socket
import stat
import struct
import subprocess
import sys
import time

from gi.repository import Gio, GLib

CONTROL = os.environ.get(
    "GNOME_KEYRING_CONTROL", f"/run/user/{os.getuid()}/keyring"
)
SOCKET_PATH = os.path.join(CONTROL, "control")
PASSWORD_FILE = os.path.expanduser("~/.local/share/keyrings/login-password")
LOGIN = "/org/freedesktop/secrets/collection/login"
DEFAULT = LOGIN
OP_UNLOCK = 1
OP_CHANGE = 2
OP_QUIT = 3
RESULT_OK = 0


def recv_exact(sock, size):
    data = b""
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise ConnectionError("control socket closed")
        data += chunk
    return data


def control_call(op, fields=()):
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(5)
    sock.connect(SOCKET_PATH)
    sock.sendall(b"\x00")
    body = struct.pack(">I", op)
    for field in fields:
        body += struct.pack(">I", len(field)) + field
    sock.sendall(struct.pack(">I", 4 + len(body)) + body)
    packet_size = struct.unpack(">I", recv_exact(sock, 4))[0]
    payload = recv_exact(sock, packet_size - 4)
    sock.close()
    if len(payload) < 4:
        raise RuntimeError("short control response")
    return struct.unpack(">I", payload[:4])[0]


def locked(path):
    result = subprocess.run(
        [
            "busctl",
            "--user",
            "get-property",
            "org.freedesktop.secrets",
            path,
            "org.freedesktop.Secret.Collection",
            "Locked",
        ],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return None
    return result.stdout.strip() == "b true"


def bus_ready():
    return locked(LOGIN) is not None


def wait_ready(seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if os.path.exists(SOCKET_PATH) and bus_ready():
            return True
        time.sleep(0.2)
    return False


def stop_daemon():
    """Stop a daemon that owns the control socket but never took the bus name."""
    if os.path.exists(SOCKET_PATH):
        try:
            control_call(OP_QUIT)
        except OSError:
            pass
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline and os.path.exists(SOCKET_PATH):
        time.sleep(0.1)
    if os.path.exists(SOCKET_PATH):
        subprocess.run(
            ["systemctl", "--user", "stop", "gnome-keyring-daemon.service"],
            check=False, capture_output=True, timeout=30,
        )
        subprocess.run(["pkill", "-x", "gnome-keyring-d"], check=False)
        time.sleep(1)
        try:
            os.unlink(SOCKET_PATH)
        except OSError:
            pass


def activate_daemon():
    # Start the packaged user unit (gnome-keyring-daemon.service, socket
    # activated, control dir %t/keyring). It joins the systemd user bus, the
    # one every service and the desktop share. D-Bus name activation is only a
    # fallback: dbus-broker can keep an old activation for the name pending
    # forever when the activated process exits without taking the name, and
    # then a new StartServiceByName just waits behind it.
    started = subprocess.run(
        ["systemctl", "--user", "start", "gnome-keyring-daemon.service"],
        check=False,
        capture_output=True,
        text=True,
        timeout=30,
    )
    if started.returncode == 0:
        return
    subprocess.run(
        [
            "busctl", "--user", "--timeout=10", "call",
            "org.freedesktop.DBus", "/org/freedesktop/DBus",
            "org.freedesktop.DBus", "StartServiceByName", "su",
            "org.freedesktop.secrets", "0",
        ],
        check=False,
        capture_output=True,
        text=True,
        timeout=15,
    )


def ensure_daemon():
    # Login races: PAM or an app may start the daemon just before this runs.
    # Wait for that one first. Never start a second one beside it.
    if wait_ready(20):
        return
    # Still not on the bus. If a daemon holds the socket it is stuck (it was
    # activated before the session bus was usable): stop it and activate again.
    if os.path.exists(SOCKET_PATH):
        stop_daemon()
    activate_daemon()
    if wait_ready(15):
        return
    raise RuntimeError("gnome-keyring daemon did not become ready")


def restart_daemon():
    stop_daemon()
    activate_daemon()
    if not wait_ready(15):
        raise RuntimeError("gnome-keyring daemon did not restart")


def read_password():
    with open(PASSWORD_FILE, "rb") as handle:
        password = handle.read()
    if password.endswith(b"\n"):
        password = password[:-1]
    if not password:
        raise RuntimeError("login keyring password file is empty")
    return password


def write_password(password):
    directory = os.path.dirname(PASSWORD_FILE)
    os.makedirs(directory, mode=0o700, exist_ok=True)
    fd = os.open(PASSWORD_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, password + b"\n")
    finally:
        os.close(fd)
    os.chmod(PASSWORD_FILE, stat.S_IRUSR | stat.S_IWUSR)


def unlock_login(password):
    if not locked(LOGIN):
        return True
    result = control_call(OP_UNLOCK, (password,))
    return result == RESULT_OK and locked(LOGIN) is False


def prompt_unlock(path):
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    unlocked, prompt = bus.call_sync(
        "org.freedesktop.secrets",
        "/org/freedesktop/secrets",
        "org.freedesktop.Secret.Service",
        "Unlock",
        GLib.Variant("(ao)", ([path],)),
        GLib.VariantType("(aoo)"),
        Gio.DBusCallFlags.NONE,
        -1,
        None,
    ).unpack()
    if prompt == "/":
        return path in unlocked or locked(path) is False

    loop = GLib.MainLoop()
    state = {"done": False, "dismissed": None}

    def on_completed(_conn, _sender, _path, _iface, _signal, params):
        state["dismissed"] = params.unpack()[0]
        state["done"] = True
        loop.quit()

    bus.signal_subscribe(
        "org.freedesktop.secrets",
        "org.freedesktop.Secret.Prompt",
        "Completed",
        prompt,
        None,
        Gio.DBusSignalFlags.NONE,
        on_completed,
    )

    def timeout():
        if not state["done"]:
            loop.quit()
        return False

    GLib.timeout_add(2000, timeout)
    bus.call(
        "org.freedesktop.secrets",
        prompt,
        "org.freedesktop.Secret.Prompt",
        "Prompt",
        GLib.Variant("(s)", ("",)),
        None,
        Gio.DBusCallFlags.NONE,
        -1,
        None,
        None,
        None,
    )
    loop.run()
    return state["done"] and state["dismissed"] is False and locked(path) is False


def main():
    ensure_daemon()
    if not os.path.exists(PASSWORD_FILE):
        if not unlock_login(b""):
            restart_daemon()
            if not unlock_login(b""):
                print("blank login keyring could not be opened", file=sys.stderr)
                return 1
        password = os.urandom(24)
        # Control protocol carries the password as a string, so keep it textual.
        password = password.hex().encode()
        result = control_call(OP_CHANGE, (b"", password))
        if result != RESULT_OK:
            print("could not set the login keyring password", file=sys.stderr)
            return 1
        write_password(password)
    else:
        password = read_password()
        if not unlock_login(password):
            print("saved login keyring password was rejected", file=sys.stderr)
            return 1

    if locked(DEFAULT) and not prompt_unlock(DEFAULT):
        print("default keyring stayed locked", file=sys.stderr)
        print(f"login_locked={locked(LOGIN)} default_locked={locked(DEFAULT)}")
        return 1

    print(f"login_locked={locked(LOGIN)} default_locked={locked(DEFAULT)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"unlock-login-keyring: {exc}", file=sys.stderr)
        raise SystemExit(1)
PYEOF
    chmod 755 "$BIN_DIR/unlock-login-keyring"
}

writeUnit() {
    cat >"$UNIT_DIR/$UNIT" <<'UNITEOF'
[Unit]
Description=Unlock GNOME login keyring for default Secret Service access
After=graphical-session.target
Before=xdg-desktop-autostart.target
PartOf=graphical-session.target
Wants=gnome-keyring-daemon.socket
After=gnome-keyring-daemon.socket
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Type=oneshot
ExecStart=%h/.local/bin/unlock-login-keyring
RemainAfterExit=yes
TimeoutStartSec=90
Restart=on-failure
RestartSec=5

[Install]
WantedBy=graphical-session.target
UNITEOF
}

fixXinitrc() {
    # startx with dbus-run-session makes a second, private session bus: the
    # desktop apps use it while services use the systemd user bus, so the
    # keyring this unit opens is not the one the apps see. Put dwm on the user
    # bus when it exists. Backup: ~/.xinitrc.before-keyring-fix.
    rc="$HOME/.xinitrc"
    [ -f "$rc" ] || return 0
    grep -q "dbus-run-session -- sh -c 'exec dwm'" "$rc" || return 0
    grep -q 'DBUS_SESSION_BUS_ADDRESS="unix:path=' "$rc" && return 0
    cp -p "$rc" "$rc.before-keyring-fix"
    awk '
        /^exec dbus-run-session -- sh -c .exec dwm.$/ && !done {
            print "# Use the systemd user bus when it exists (one bus for services and apps)."
            print "bus=\"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus\""
            print "if [ -S \"$bus\" ]; then"
            print "    export DBUS_SESSION_BUS_ADDRESS=\"unix:path=$bus\""
            print "    exec dwm"
            print "fi"
            done = 1
        }
        { print }
    ' "$rc.before-keyring-fix" >"$rc"
    printf "%b\n" "${YELLOW}~/.xinitrc now uses the systemd user bus; log out and start X again${RC}"
}

# The helper gives an empty login keyring a random password and stores it in
# PASSWORD_FILE. Ask before that first re-key; skip when the file exists.
confirmRekey() {
    [ -f "$HOME/.local/share/keyrings/login-password" ] && return 0
    printf "%b\n" "${YELLOW}This sets a random password on your login keyring and saves it in${RC}"
    printf "%b\n" "${YELLOW}~/.local/share/keyrings/login-password (mode 600), next to the keyring.${RC}"
    printf "%b\n" "${YELLOW}Anyone who can read your home directory can read both.${RC}"
    printf "%b" "${YELLOW}Continue? [y/N]: ${RC}"
    answer=""
    readMenuChoice answer || answer=""
    case "$answer" in
        y | Y | yes | YES) return 0 ;;
        *)
            printf "%b\n" "${RED}Cancelled, nothing changed${RC}"
            exit 0
            ;;
    esac
}

setup() {
    command_exists busctl || {
        printf "%b\n" "${RED}busctl (systemd) is required${RC}"
        exit 1
    }
    command_exists gnome-keyring-daemon || {
        printf "%b\n" "${RED}gnome-keyring is not installed${RC}"
        exit 1
    }
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] would install $BIN_DIR/unlock-login-keyring and $UNIT_DIR/$UNIT${RC}"
        return 0
    fi
    confirmRekey
    mkdir -p "$BIN_DIR" "$UNIT_DIR"
    writeHelper
    writeUnit
    fixXinitrc
    # An XDG autostart copy would run it a second time.
    old="$HOME/.config/autostart/unlock-login-keyring.desktop"
    [ -f "$old" ] && mv "$old" "$old.disabled-by-rahul-tab"
    systemctl --user daemon-reload
    # Packaged socket unit: the daemon starts on the systemd user bus on first use.
    systemctl --user enable --now gnome-keyring-daemon.socket || true
    systemctl --user enable "$UNIT"
    systemctl --user reset-failed "$UNIT" 2>/dev/null || true
    systemctl --user restart "$UNIT" || printf "%b\n" "${YELLOW}Unit failed now; it retries at login. Check: journalctl --user -u unlock-login-keyring${RC}"
    printf "%b\n" "${GREEN}$UNIT enabled${RC}"
}

setup
