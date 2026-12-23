#!/system/bin/sh
# Binds the nui-api sidecar (busybox httpd) to <lan>.1:8088, where <lan> is the LAN in effect from
# run/repeater/lan (default 192.168.100; spec 001 R2·D4). Shared by heal.sh and repeater.sh (LAN move),
# so the sidecar stays LAN-only whichever address the LAN has. A listener on a stale address is
# killed and restarted; one already on the right address is left alone.
BB=${BB:-/system/bin/busybox}
NUI=${NUI:-/data/local/nui}
L=$("$BB" cat "$NUI/run/repeater/lan" 2>/dev/null)
case "$L" in 192.168.1[0-9][0-9]) ;; *) L=192.168.100 ;; esac
[ -x "$NUI/api/cgi-bin/api" ] || exit 0
"$BB" netstat -ltn 2>/dev/null | "$BB" grep -q " $L\.1:8088 " && exit 0
for p in $("$BB" pgrep -f 'httpd -f -p [0-9.]*:8088' 2>/dev/null); do "$BB" kill "$p" 2>/dev/null; done
"$BB" setsid "$BB" httpd -f -p "$L.1:8088" -h "$NUI/api" </dev/null >/dev/null 2>&1 &
exit 0
