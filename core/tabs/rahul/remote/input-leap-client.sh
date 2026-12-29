#!/bin/sh -e

. ../../common-script.sh
. ../rahul-common.sh

# Input Leap client as a systemd user service that recovers from a hang.
# Why: input-leapc 3.0.3 can freeze after a clipboard error. The server then
# drops it, the client socket sits in CLOSE-WAIT and --restart never fires.
# The wrapper runs the client in the foreground and kills it when a CLOSE-WAIT
# socket to the server port lasts two checks (10s apart); systemd restarts it.
# Settings: ~/.config/rahul/remote.env (see remote.env.example).
RAHUL_REMOTE_ENV="${RAHUL_REMOTE_ENV:-$HOME/.config/rahul/remote.env}"
INPUT_LEAP_SERVER="${INPUT_LEAP_SERVER:-}"
INPUT_LEAP_NAME="${INPUT_LEAP_NAME:-}"
# shellcheck disable=SC1090
[ -r "$RAHUL_REMOTE_ENV" ] && . "$RAHUL_REMOTE_ENV"

BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT="input-leap-client.service"
# dwm-titus: graphical-session.target is never really stopped at logout
# (systemd refuses a manual stop), so a unit wanted by it is not started again
# at the next login. The wm shim is stopped and started on every login: use it.
SESSION_UNIT="graphical-session.target"
if systemctl --user cat wm-graphical-session.service >/dev/null 2>&1; then
    SESSION_UNIT="wm-graphical-session.service"
fi

askSettings() {
    if [ -z "$INPUT_LEAP_SERVER" ]; then
        printf "%b" "${YELLOW}Input Leap server address (host or host:port): ${RC}"
        read -r INPUT_LEAP_SERVER || true
    fi
    INPUT_LEAP_NAME="${INPUT_LEAP_NAME:-$(hostname 2>/dev/null || printf client)}"
    case "$INPUT_LEAP_SERVER$INPUT_LEAP_NAME" in
        "" | *[!A-Za-z0-9._:-]*)
            printf "%b\n" "${RED}Server and name may only use letters, digits, dot, underscore, colon and dash${RC}"
            exit 1
            ;;
    esac
    [ -n "$INPUT_LEAP_SERVER" ] || {
        printf "%b\n" "${RED}No server address${RC}"
        exit 1
    }
}

writeWrapper() {
    cat >"$BIN_DIR/input-leap-client-run" <<'WRAP'
#!/bin/sh
# input-leap-client-run NAME HOST[:PORT]
name=$1
server=$2
port=${server##*:}
[ "$port" = "$server" ] && port=24800
input-leapc --no-daemon --no-restart --name "$name" "$server" &
pid=$!
trap 'kill "$pid" 2>/dev/null' TERM INT
bad=0
while kill -0 "$pid" 2>/dev/null; do
    sleep 10 &
    wait $! || true
    if [ -n "$(ss -H -tn state close-wait "dport = :$port" 2>/dev/null)" ]; then
        bad=$((bad + 1))
    else
        bad=0
    fi
    if [ "$bad" -ge 2 ]; then
        echo "input-leap-client-run: link to port $port stuck in CLOSE-WAIT, killing client" >&2
        kill -KILL "$pid" 2>/dev/null
    fi
done
wait "$pid"
WRAP
    chmod 755 "$BIN_DIR/input-leap-client-run"
}

writeUnit() {
    cat >"$UNIT_DIR/$UNIT" <<UNITEOF
[Unit]
Description=Input Leap client with hang recovery
PartOf=$SESSION_UNIT
After=$SESSION_UNIT

[Service]
ExecStart=$BIN_DIR/input-leap-client-run $INPUT_LEAP_NAME $INPUT_LEAP_SERVER
Restart=always
RestartSec=3

[Install]
WantedBy=$SESSION_UNIT
UNITEOF
}

setup() {
    command_exists input-leapc || {
        printf "%b\n" "${RED}input-leapc is not installed. Install the input-leap package first.${RC}"
        exit 1
    }
    command_exists ss || {
        printf "%b\n" "${RED}ss (iproute2) is required${RC}"
        exit 1
    }
    askSettings
    if isDryRun; then
        printf "%b\n" "${YELLOW}[dry-run] would write $BIN_DIR/input-leap-client-run and $UNIT_DIR/$UNIT for $INPUT_LEAP_NAME -> $INPUT_LEAP_SERVER${RC}"
        return 0
    fi
    mkdir -p "$BIN_DIR" "$UNIT_DIR"
    writeWrapper
    writeUnit
    # Any other autostart entry that runs input-leapc starts a second client.
    # systemd-xdg-autostart-generator reads EVERY file in the autostart dir,
    # whatever its extension, so a renamed copy still runs: move it out.
    keep="$HOME/.config/rahul-disabled-autostart"
    for f in "$HOME"/.config/autostart/*; do
        [ -f "$f" ] || continue
        grep -qs 'input-leapc' "$f" || continue
        mkdir -p "$keep"
        mv -f "$f" "$keep/$(basename "$f")"
        printf "%b\n" "${YELLOW}moved old autostart entry $f to $keep${RC}"
    done
    # System-wide entries: hide them for this user only.
    for f in /etc/xdg/autostart/*; do
        [ -f "$f" ] || continue
        grep -qs 'input-leapc' "$f" || continue
        mkdir -p "$HOME/.config/autostart"
        printf '[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n' "$(basename "$f" .desktop)" >"$HOME/.config/autostart/$(basename "$f")"
    done
    systemctl --user daemon-reload
    systemctl --user enable "$UNIT"
    pkill -x input-leapc 2>/dev/null || true
    systemctl --user restart "$UNIT"
    printf "%b\n" "${GREEN}$UNIT enabled and started${RC}"
}

setup
