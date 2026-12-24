#!/usr/bin/env bash
# Host tests for install.sh's repeater steps (nui-api/install-lib.sh, spec 001 §2), against the stubbed
# device of tests/lib.sh: `dev "sh $R ..."` runs the real repeater.sh in a fake device world; pm, dumpsys
# and adb install/pull are test functions that model the vendor package. Nothing touches a device.
#   bash nui-api/tests/install_test.sh [test-name-substring]
. "$(dirname "$0")/lib.sh"
. "$T_ROOT/nui-api/install-lib.sh"
ONLY=${1:-}
R=/data/local/nui/bin/repeater.sh
STOCK_POLL=1; ROLLBACK_WAIT=2
say() { echo "    say: $*" >> "$W/install.out"; }
warn() { echo "    warn: $*" >> "$W/install.out"; }
# The vendor package: $W/pkg holds "<path> <versionCode>"; $W/ui_breaks_with holds the versionCode whose
# app never starts Jetty (installing it removes $W/ui_ok, restoring any other brings it back).
pkg_set() { echo "$1 $2" > "$W/pkg"; if [ "$2" = "$(cat "$W/ui_breaks_with" 2>/dev/null)" ]; then rm -f "$W/ui_ok"; else touch "$W/ui_ok"; fi; }
dev() {
  echo "dev $*" >> "$W/install.log"
  case "$*" in
    "sh $R "*) rep ${1#"sh $R "} ;;
    "pm path com.mifiservice.hello") echo "package:$(cut -d' ' -f1 "$W/pkg")" ;;
    "dumpsys package com.mifiservice.hello") echo "    versionCode=$(cut -d' ' -f2 "$W/pkg") targetSdk=19" ;;
    "pm uninstall com.mifiservice.hello") [ -f "$W/pm_uninstall_fails" ] && return 1; pkg_set /system/priv-app/MifiService.apk 1 ;;
  esac
  return 0
}
adb() {
  echo "adb $*" >> "$W/install.log"
  case "$1" in
    install) [ -f "$W/adb_install_fails" ] && return 1; pkg_set /data/app/com.mifiservice.hello-1.apk "$(cat "$3.vc")" ;;
  esac
}
connect_home() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(printf 'correct-horse\n' | rep request join 0 wifi_backup HomeNet)" switching "join answer"; wait_idle
}

t_fresh_rollback_with_broken_ui() {
  # S1 + #1-S10: a fresh install whose new vendor app never starts Jetty. stop --rollback must not leave a
  # recovery file, the rollback must run, and the stock app must come back verified.
  echo 1001 > "$W/ui_breaks_with"; pkg_set /data/app/com.mifiservice.hello-1.apk 1001
  CLASS=fresh HOLD="" CKPT_NUI="" V0=1 REP_STATUS="" REP_PKG=""
  rollback "the patched app didn't come up"
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  has "$W/install.log" "dev sh $R stop --rollback"
  has "$W/install.log" "dev pm uninstall com.mifiservice.hello"
  eq "$REP_STATUS" "rolled back" "REP_STATUS"
  eq "$REP_PKG" "rolled back to the stock vendor app" "REP_PKG"
  has "$NUI/run/repeater/result" "code=stopped recovery=tethered"
}

t_upgrade_rollback_with_broken_ui() {
  # The upgrade's stop already ran under the hold: it isn't repeated, and the checkpoint is restored.
  connect_home
  pkg_set /data/app/com.mifiservice.hello-1.apk 1001
  tok=$(rep hold); rep stop --token "$tok" >/dev/null
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  echo 1002 > "$W/ui_breaks_with"; pkg_set /data/app/com.mifiservice.hello-1.apk 1002   # the new app: no Jetty
  echo 1001 > "$W/ckpt.apk.vc"; echo apk > "$W/ckpt.apk"
  : > "$W/install.log"
  CLASS=upgrade HOLD=$tok CKPT_NUI="$W/ckpt.apk" V0=1001 REP_STATUS="" REP_PKG=""
  rollback "the patched app didn't come up"
  hasnt "$W/install.log" "repeater.sh stop"
  has "$W/install.log" "adb install -r $W/ckpt.apk"
  eq "$REP_STATUS" "rolled back" "REP_STATUS"
  eq "$REP_PKG" "rolled back to the previous patched version (versionCode 1001)" "REP_PKG"
  eq "$(rep stock-check)" ok "stock verified after the rollback"
}

t_rollback_after_plain_stop_left_ui_only_recovery() {
  # A stop that ran while the UI was down left recovery=pending with nothing left to do: that alone
  # doesn't block the rollback (the radio is the vendor's; only the UI fails).
  connect_home
  rm "$W/ui_ok"; rep stop >/dev/null
  ok [ -f "$NUI/run/repeater/recovery" ]
  eq "$(rep handoff-check --rollback)" ok "rollback check with a UI-only recovery file"
  no rep handoff-check >/dev/null                  # installing a NEW app still needs stock verified
  touch "$NUI/run/repeater.on"
  eq "$(rep handoff-check --rollback)" "flag present" "but never while the radio is ours"
}

t_rollback_refused_reports_truthfully() {
  connect_home                                     # a running session: the radio is ours
  pkg_set /data/app/com.mifiservice.hello-1.apk 1002
  CLASS=upgrade HOLD=sometoken CKPT_NUI="$W/ckpt.apk" V0=1001 REP_STATUS="" REP_PKG=""; echo 1001 > "$W/ckpt.apk.vc"; echo apk > "$W/ckpt.apk"
  rollback "x"
  eq "$REP_STATUS" "rollback not attempted" "REP_STATUS"
  has "$W/install.out" "not touching the vendor app"
  hasnt "$W/install.log" "adb install"
}

t_rollback_failure_is_reported() {
  pkg_set /data/app/com.mifiservice.hello-1.apk 1001
  touch "$W/pm_uninstall_fails"
  CLASS=fresh HOLD="" CKPT_NUI="" V0=1 REP_STATUS="" REP_PKG=""
  rollback "x"
  eq "$REP_STATUS" "rollback failed" "REP_STATUS"
  case "$REP_PKG" in "ROLLBACK FAILED: the vendor app is still at /data/app/"*) ;; *) t_fail "REP_PKG: $REP_PKG" ;; esac
}

for t in t_fresh_rollback_with_broken_ui t_upgrade_rollback_with_broken_ui t_rollback_after_plain_stop_left_ui_only_recovery \
         t_rollback_refused_reports_truthfully t_rollback_failure_is_reported; do
  case "$t" in *"$ONLY"*) t_run "${t#t_}" "$t" ;; esac
done
echo
echo "install-lib.sh: $TPASS passed, $TFAIL failed  (fake device worlds kept in $T_RUNDIR)"
[ "$TFAIL" = 0 ]
