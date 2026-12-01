#!/system/bin/sh
# newui persistence healer + nui-api sidecar launcher.
# Launched detached from /system/bin/initmifiservice.sh on every boot. Re-applies newui over the
# vendor app's boot-time stock extraction, and starts the LAN-only nui-api backend sidecar.
# Entirely under /data/local/nui — remove that dir (+ reboot) to fully revert. Added 2026-11-30.
BB=/system/bin/busybox
SRC=/data/local/nui
umask 022   # init starts us with umask 000: without this every file we (and httpd/CGI) create is world-writable
J=/data/data/com.mifiservice.hello/files/jetty

# --- permissions: heal.sh runs as root at boot, so nothing under $SRC may be writable by apps ---
# (adb push creates 777 dirs / 666 files.) Root-owned, dirs 755, files 644, scripts 755, tokens 600.
# Only the SMS helper's Dalvik cache belongs to radio (uid 1001), which runs the helper.
"$BB" chown -R 0:0 "$SRC" 2>/dev/null
"$BB" find "$SRC" -type d -exec "$BB" chmod 755 {} + 2>/dev/null
"$BB" find "$SRC" -type f -exec "$BB" chmod 644 {} + 2>/dev/null
for x in "$SRC/heal.sh" "$SRC/api/cgi-bin/api" "$SRC"/bin/*.sh; do [ -f "$x" ] && "$BB" chmod 755 "$x"; done
[ -f "$SRC/run/tokens" ] && "$BB" chmod 600 "$SRC/run/tokens"
[ -d "$SRC/run/dalvik/dalvik-cache" ] && "$BB" chown -R 1001:1001 "$SRC/run/dalvik/dalvik-cache"

# --- nui-api sidecar: backend features (SMS etc.), bound to the LAN IP only ---
if [ -x "$SRC/api/cgi-bin/api" ]; then
  "$BB" netstat -ltn 2>/dev/null | "$BB" grep -q ':8088 ' || \
    "$BB" setsid "$BB" httpd -f -p 192.168.100.1:8088 -h "$SRC/api" </dev/null >/dev/null 2>&1 &
  # defense-in-depth: drop :8088 on the cellular side (it already binds LAN-only)
  # (system iptables: this busybox has no iptables applet, so the old "$BB iptables" never added the rule)
  /system/bin/iptables -C INPUT -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null || \
    /system/bin/iptables -I INPUT 1 -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null
  # Warm the SMS helper's private Dalvik cache (same ANDROID_DATA as funcNo 3404). A cold cache
  # takes ~13 s to build (it also optimizes the framework jars, ~25 MB), close to the UI's 15 s
  # timeout; afterwards a send starts in ~1 s. --dry-run never sends anything.
  # The helper runs as radio (uid 1001, see funcNo 3404), so the cache dir must be writable by radio.
  if [ -f "$SRC/bin/nui-sms.dex" ]; then
    "$BB" mkdir -p "$SRC/run/dalvik/dalvik-cache"
    "$BB" chown 1001:1001 "$SRC/run/dalvik/dalvik-cache"; "$BB" chmod 755 "$SRC/run/dalvik/dalvik-cache"
    ANDROID_DATA="$SRC/run/dalvik" CLASSPATH="$SRC/bin/nui-sms.dex" \
      /system/xbin/su 1001 /system/bin/app_process /system/bin NuiSmsSend +10000000000 d2FybQ== warmup --dry-run >/dev/null 2>&1 &
  fi
fi

# --- background loop: import incoming SMS (every 10 s, even with no browser open), battery log, access control ---
P="$SRC/run/import-loop.pid"
# Guard against a second loop; check the command line, since a stale pid can be reused after a reboot.
if [ -f "$SRC/bin/sms-import.sh" ] && ! "$BB" grep -q sms-import "/proc/$("$BB" cat "$P" 2>/dev/null)/cmdline" 2>/dev/null; then
  # Every 10 s: import SMS. Every 6th tick (60 s): log a battery reading for the Battery page, and make sure
  # the Wi-Fi access-control rules are in place (re-applied at boot, if netd drops them, or the USB client changes).
  "$BB" setsid /system/bin/sh -c 'echo $$ > '"$P"'; n=0; while :; do /system/bin/sh '"$SRC"'/bin/sms-import.sh; [ $((n % 6)) = 0 ] && { /system/bin/sh '"$SRC"'/bin/battery-sample.sh; /system/bin/sh '"$SRC"'/bin/acl.sh ensure; }; n=$((n+1)); sleep 10; done' \
    </dev/null >/dev/null 2>&1 &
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
