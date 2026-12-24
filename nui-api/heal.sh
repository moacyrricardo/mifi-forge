#!/system/bin/sh
# newui persistence healer + nui-api sidecar launcher.
# Launched detached from /system/bin/initmifiservice.sh on every boot. Re-applies newui over the
# vendor app's boot-time stock extraction, and starts the LAN-only nui-api backend sidecar.
# Entirely under /data/local/nui — remove that dir (+ reboot) to fully revert. Added 2026-11-30.
BB=/system/bin/busybox
SRC=/data/local/nui
umask 022   # init starts us with umask 000: without this every file we (and httpd/CGI) create is world-writable
J=/data/data/com.mifiservice.hello/files/jetty
R="$SRC/bin/repeater.sh"

# --- Wi-Fi repeater, first pass: in "Wi-Fi only" the cellular block (nui_nocell) goes in before anything
# else, so the stock hotspot the vendor brings up at boot never carries client traffic or DNS to 4G
# (spec 001 §6). Idempotent; a no-op in any other mode or without the repeater.
[ -f "$R" ] && [ "$("$BB" cat "$SRC/run/repeater/mode" 2>/dev/null)" = wifi ] && /system/bin/sh "$R" block-sync >/dev/null 2>&1

# --- permissions: heal.sh runs as root at boot, so nothing under $SRC may be writable by apps ---
# (adb push creates 777 dirs / 666 files.) Root-owned, dirs 755, files 644, scripts 755, tokens 600.
# Only the SMS helper's Dalvik cache belongs to radio (uid 1001), which runs the helper.
# The repeater's private state is excluded from the sweep and kept root-only (spec 001 §6): saved
# networks (wifi/, hashed PSKs), run/repeater/ and wpa_supplicant's control dir run/wpa/: dirs 700, files 600.
"$BB" chown -R 0:0 "$SRC" 2>/dev/null
PRIV="$SRC/wifi $SRC/run/repeater $SRC/run/wpa"
"$BB" find "$SRC" \( -path "$SRC/wifi" -o -path "$SRC/run/repeater" -o -path "$SRC/run/wpa" \) -prune -o -type d -exec "$BB" chmod 755 {} + 2>/dev/null
"$BB" find "$SRC" \( -path "$SRC/wifi" -o -path "$SRC/run/repeater" -o -path "$SRC/run/wpa" \) -prune -o -type f -exec "$BB" chmod 644 {} + 2>/dev/null
for d in $PRIV; do
  [ -d "$d" ] || continue
  "$BB" find "$d" -type d -exec "$BB" chmod 700 {} + 2>/dev/null
  "$BB" find "$d" -type f -exec "$BB" chmod 600 {} + 2>/dev/null
done
EXE="$SRC/heal.sh $SRC/api/cgi-bin/api $SRC/bin/iw $SRC/bin/wpa_supplicant $SRC/bin/wpa_cli $SRC/bin/wpa_passphrase"
for x in $EXE "$SRC"/bin/*.sh; do [ -f "$x" ] && "$BB" chmod 755 "$x"; done
for x in "$SRC/run/tokens" "$SRC/run/rules.want" "$SRC/run/rules.lock" "$SRC/run/repeater.lock" "$SRC/run/scan.last"; do [ -f "$x" ] && "$BB" chmod 600 "$x"; done
[ -f "$SRC/run/repeater.on" ] && "$BB" chmod 644 "$SRC/run/repeater.on"   # the vendor app (uid 1000) reads the flag
# Post-heal check: log any mode that didn't take (names only, never contents).
want_mode() { m=$("$BB" stat -c %a "$1" 2>/dev/null) || return 0; [ "$m" = "$2" ] || echo "$("$BB" date '+%F %T') heal: $1 is $m, want $2" >> "$SRC/run/nui-api.log"; }
for d in $PRIV; do [ -d "$d" ] || continue; want_mode "$d" 700
  for f in $("$BB" find "$d" -type f 2>/dev/null); do want_mode "$f" 600; done; done
for x in $EXE "$SRC/bin/repeater.sh"; do [ -f "$x" ] && want_mode "$x" 755; done
[ -f "$SRC/run/repeater.on" ] && want_mode "$SRC/run/repeater.on" 644
[ -d "$SRC/run/dalvik/dalvik-cache" ] && "$BB" chown -R 1001:1001 "$SRC/run/dalvik/dalvik-cache"

# --- nui-api sidecar: backend features (SMS etc.), bound to the LAN IP only ---
# The address follows the LAN in effect (run/repeater/lan, default 192.168.100; the repeater may move it):
# bin/sidecar-bind.sh compares address AND port, and restarts a listener left on a stale address.
if [ -x "$SRC/api/cgi-bin/api" ]; then
  /system/bin/sh "$SRC/bin/sidecar-bind.sh"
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

# --- Wi-Fi repeater supervision: the rule guard's respawn loop, reconcile once at boot, the watchdog ---
[ -f "$R" ] && /system/bin/sh "$SRC/bin/repeater-supervise.sh" boot

# --- background loop: import incoming SMS (every 10 s, even with no browser open), battery log, access control ---
P="$SRC/run/import-loop.pid"
# Guard against a second loop; check the command line, since a stale pid can be reused after a reboot.
if [ -f "$SRC/bin/sms-import.sh" ] && ! "$BB" grep -q sms-import "/proc/$("$BB" cat "$P" 2>/dev/null)/cmdline" 2>/dev/null; then
  # Every 10 s: import SMS. Every 6th tick (60 s): first the repeater supervision (guard respawn loop,
  # reconcile/ensure; never blocks), then log a battery reading for the Battery page, and make sure
  # the Wi-Fi access-control rules are in place (re-applied at boot, if netd drops them, or the USB client changes).
  "$BB" setsid /system/bin/sh -c 'echo $$ > '"$P"'; n=0; while :; do [ $((n % 6)) = 0 ] && [ -f '"$SRC"'/bin/repeater-supervise.sh ] && /system/bin/sh '"$SRC"'/bin/repeater-supervise.sh; /system/bin/sh '"$SRC"'/bin/sms-import.sh; [ $((n % 6)) = 0 ] && { /system/bin/sh '"$SRC"'/bin/battery-sample.sh; /system/bin/sh '"$SRC"'/bin/acl.sh ensure; }; n=$((n+1)); sleep 10; done' \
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
