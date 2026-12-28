#!/bin/sh
# LightDM supplies DISPLAY and XAUTHORITY for the new X server.
export LC_ALL=C
outputs=$(/usr/bin/xrandr --current) || exit 0
if printf '%s\n' "$outputs" | /usr/bin/grep -q '^[^ ]* connected'; then
    exit 0
fi
monitors=$(/usr/bin/xrandr --listactivemonitors) || exit 0
case "$monitors" in
    'Monitors: 0') ;;
    *) exit 0 ;;
esac

if /usr/bin/xrandr --fb 1920x1080 &&
    /usr/bin/xrandr --setmonitor RustDesk-Headless 1920/508x1080/286+0+0 none; then
    exit 0
fi
/usr/bin/logger -t lightdm-headless-display "Could not create the 1920x1080 virtual monitor"
exit 0
