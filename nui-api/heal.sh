#!/system/bin/sh
# newui persistence healer + nui-api sidecar launcher.
# Launched detached from /system/bin/initmifiservice.sh on every boot. Re-applies newui over the
# vendor app's boot-time stock extraction, and starts the LAN-only nui-api backend sidecar.
# Entirely under /data/local/nui — remove that dir (+ reboot) to fully revert. Added 2026-11-30.
BB=/system/bin/busybox
SRC=/data/local/nui
J=/data/data/com.mifiservice.hello/files/jetty

# --- nui-api sidecar: backend features (SMS etc.), bound to the LAN IP only ---
if [ -x "$SRC/api/cgi-bin/api" ]; then
  "$BB" netstat -ltn 2>/dev/null | "$BB" grep -q ':8088 ' || \
    "$BB" setsid "$BB" httpd -f -p 192.168.100.1:8088 -h "$SRC/api" </dev/null >/dev/null 2>&1 &
  # defense-in-depth: drop :8088 on the cellular side (it already binds LAN-only)
  "$BB" iptables -C INPUT -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null || \
    "$BB" iptables -I INPUT 1 -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null
fi

# --- re-apply newui over the vendor app's boot-time stock asset extraction ---
i=0
while [ $i -lt 40 ]; do
  if [ -d "$J" ] && [ -f "$SRC/index.html" ]; then
    for f in index.html main.html css/nui.css; do
      cp "$SRC/$f" "$J/$f" 2>/dev/null && chown 1000:1000 "$J/$f" 2>/dev/null && chmod 600 "$J/$f" 2>/dev/null
    done
    mkdir -p "$J/js/nui" 2>/dev/null
    for p in "$SRC"/js/nui/*.js; do
      b=${p##*/}
      cp "$p" "$J/js/nui/$b" 2>/dev/null && chown 1000:1000 "$J/js/nui/$b" 2>/dev/null && chmod 600 "$J/js/nui/$b" 2>/dev/null
    done
    chown 1000:1000 "$J/js/nui" 2>/dev/null; chmod 700 "$J/js/nui" 2>/dev/null
  fi
  sleep 3
  i=$((i+1))
done
