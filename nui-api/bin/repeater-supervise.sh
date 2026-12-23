#!/system/bin/sh
# Repeater supervision for heal.sh (spec 001 §6). heal.sh runs it once at start ("boot") and as the FIRST
# action of every 60 s pass of its background loop. It never blocks and never takes the radio lock: it
# only checks pid files and starts setsid children, so the loop keeps its ≤ 65 s supervision bound
# whatever a switch (up to 410 s), a recovery (245 s) or a resume (345 s) is doing.
#   1. the rule guard's respawn loop (restarted if its pid is gone);
#   2. reconcile: once at boot, later only while run/repeater/recovery or run/repeater/commit exists;
#   3. ensure (the watchdog): on every pass, unless still running.
BB=/system/bin/busybox
NUI=/data/local/nui
RUN=$NUI/run
R=$NUI/bin/repeater.sh
[ -f "$R" ] || exit 0
alive() { p=$("$BB" cat "$1" 2>/dev/null); [ -n "$p" ] && "$BB" tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | "$BB" grep -q "$2"; }
# spawn <pidfile> <command...>: a setsid child that records its own pid and then execs the command
spawn() { "$BB" setsid /system/bin/sh -c 'echo $$ > "$0"; exec "$@"' "$@" </dev/null >/dev/null 2>&1 & }

# 1. Guard first. One-line respawn loop: a crashed guard is back within about 1 s.
alive "$RUN/guard.pid" repeater-guard-loop || \
  "$BB" setsid /system/bin/sh -c 'echo $$ > "$1"; while :; do /system/bin/sh "$2" guard; /system/bin/busybox sleep 1; done' \
    repeater-guard-loop "$RUN/guard.pid" "$R" </dev/null >/dev/null 2>&1 &

# 2. reconcile (background, never twice)
if [ "$1" = boot ] || [ -f "$RUN/repeater/recovery" ] || [ -f "$RUN/repeater/commit" ]; then
  alive "$RUN/reconcile.pid" "repeater.sh reconcile" || spawn "$RUN/reconcile.pid" /system/bin/sh "$R" reconcile
fi

# 3. ensure (background, never twice). It exits by itself in 4G-only mode.
alive "$RUN/ensure.pid" "repeater.sh ensure" || spawn "$RUN/ensure.pid" /system/bin/sh "$R" ensure
exit 0
