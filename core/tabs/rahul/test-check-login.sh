#!/bin/sh -e

# Fixture test for check-login.sh. Touches only a temp dir. Run from this folder.
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/xs" "$W/xg" "$W/ldm/lightdm.conf.d" "$W/bin"
export RAHUL_XSESSIONS_DIR="$W/xs" RAHUL_XGREETERS_DIR="$W/xg" RAHUL_WSESSIONS_DIR="$W/ws"
export RAHUL_LIGHTDM_CONF="$W/ldm/lightdm.conf" RAHUL_LIGHTDM_CONF_D="$W/ldm/lightdm.conf.d"
export RAHUL_XINITRC="$W/xinitrc" RAHUL_LOGIN_REPAIR=0 RAHUL_HOME="$W/none" HOME="$W/home"

run() { sh ./check-login.sh >"$W/out" 2>&1; }
expectFail() {
    if run; then printf "FAIL (passed): %s\n" "$1"; cat "$W/out"; exit 1; fi
    grep -q "$2" "$W/out" || { printf "FAIL (no '%s'): %s\n" "$2" "$1"; cat "$W/out"; exit 1; }
}
expectPass() { run || { printf "FAIL (failed): %s\n" "$1"; cat "$W/out"; exit 1; }; }

printf '[Desktop Entry]\nExec=%s/bin/dwm-session\n' "$W" >"$W/xs/dwm.desktop"
expectFail "missing Exec target" "missing or not executable"
printf '#!/bin/sh\n' >"$W/bin/dwm-session"
expectFail "target not executable" "missing or not executable"
chmod 755 "$W/bin/dwm-session"
expectPass "healthy session"

printf '[Seat:*]\nuser-session=ghost\n' >"$W/ldm/lightdm.conf"
expectFail "user-session without file" "user-session=ghost"
printf '[Seat:*]\n#user-session=ghost\nuser-session=dwm\n' >"$W/ldm/lightdm.conf"
expectPass "user-session named dwm"
printf '[Seat:*]\nautologin-session=ghost\n' >"$W/ldm/lightdm.conf.d/50-auto.conf"
expectFail "autologin-session without file" "autologin-session=ghost"
rm "$W/ldm/lightdm.conf.d/50-auto.conf"

printf '[Seat:*]\ngreeter-session=nogreeter\n' >"$W/ldm/lightdm.conf.d/60-g.conf"
expectFail "greeter without file" "greeter-session=nogreeter"
: >"$W/xg/nogreeter.desktop"
expectPass "greeter present"

printf 'exec startkde\n' >"$W/xinitrc"
expectFail "xinitrc without dwm" "does not run dwm"
printf 'exec dwm-session\n' >"$W/xinitrc"
expectPass "xinitrc runs dwm"
echo "check-login tests ok"
