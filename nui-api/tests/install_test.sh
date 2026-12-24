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
    "cat $OURS_RECORD 2>/dev/null") cat "$W/record" 2>/dev/null ;;
    "busybox sha256sum "*" 2>/dev/null") sha256sum "$W/device.apk" ;;
    "busybox sha256sum "*" > $OURS_RECORD.tmp"*) { sha256sum "$W/device.apk"; echo "$*" | sed -n 's/.* echo \([0-9]*\) >>.*/\1/p'; } > "$W/record" ;;
    "rm -f $OURS_RECORD") rm -f "$W/record" ;;
    "busybox sed -n 2p $OURS_RECORD 2>/dev/null") sed -n 2p "$W/record" 2>/dev/null ;;
  esac
  return 0
}
adb() {
  echo "adb $*" >> "$W/install.log"
  case "$1" in
    install) [ -f "$W/adb_install_fails" ] && return 1; pkg_set /data/app/com.mifiservice.hello-1.apk "$(cat "$3.vc")" ;;
    pull) [ -f "$W/pull_fails" ] && return 1; cp "$W/device.apk" "$3" ;;   # the installed APK on the device
  esac
}
# build.sh --verify-ours stand-in: an "APK" is ours when its first line is "ours" (the real check, on real
# APKs, is covered by test_patch_mifiservice.py)
ckpt_world() {
  PATCH="$W/patch"; TMPD="$W/tmpd"; CKPT_DIR="$W/webui-backup/mifiservice-apk-nui"; mkdir -p "$PATCH" "$TMPD"
  printf '#!/bin/sh\n[ "$1" = --verify-ours ] && head -1 "$2" | grep -qx ours && exit 0\necho "mifiservice-patch: not our patched vendor app" >&2; exit 4\n' > "$PATCH/build.sh"
  chmod 755 "$PATCH/build.sh"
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

t_checkpoints_are_named_by_hash_and_kept() {
  # S2: every upgrade used to overwrite MifiService-nui-v1001.apk. Now each verified copy keeps its own name.
  ckpt_world
  printf 'ours\nbuild A\n' > "$W/device.apk"
  ok checkpoint_installed /data/app/com.mifiservice.hello-1.apk
  a=$CKPT_NUI; sha_a=$(sha256sum "$W/device.apk" | cut -c1-64)
  eq "$a" "$CKPT_DIR/MifiService-nui-$sha_a.apk" "named by its SHA-256"
  ckpt_mark_good "$a"
  printf 'ours\nbuild B\n' > "$W/device.apk"
  ok checkpoint_installed /data/app/com.mifiservice.hello-1.apk
  ok [ "$CKPT_NUI" != "$a" ]
  ok [ -f "$a" ]                                   # the earlier good copy is still there
  eq "$(cat "$CKPT_DIR/LAST_GOOD")" "MifiService-nui-$sha_a.apk" "LAST_GOOD until the next one is seen working"
  (cd "$CKPT_DIR" && sha256sum -c --quiet SHA256SUMS) || t_fail "SHA256SUMS doesn't verify"
  eq "$(wc -l < "$CKPT_DIR/SHA256SUMS")" 2 "two checkpoints listed"
  ok checkpoint_installed /data/app/com.mifiservice.hello-1.apk   # the same copy again: listed once
  eq "$(wc -l < "$CKPT_DIR/SHA256SUMS")" 2 "no duplicate entry"
}

t_checkpoint_refuses_a_bad_pull() {
  ckpt_world
  touch "$W/pull_fails"
  no checkpoint_installed /data/app/x.apk
  eq "$CKPT_NUI" "" "no checkpoint after a failed pull"
  eq "$CKPT_WHY" "adb pull /data/app/x.apk failed" "why"
  rm "$W/pull_fails"; : > "$W/device.apk"
  no checkpoint_installed /data/app/x.apk
  eq "$CKPT_WHY" "the copy is missing or empty" "empty pull"
  printf 'vendor\n' > "$W/device.apk"
  no checkpoint_installed /data/app/x.apk
  eq "$CKPT_WHY" "not our patched vendor app" "verification"
  eq "$CKPT_NUI" "" "still no checkpoint"
  [ ! -d "$CKPT_DIR" ] || eq "$(ls "$CKPT_DIR" | wc -l)" 0 "nothing saved"
}

# a real APK for axml-versioncode.py --ours (the synthetic one from test_patch_mifiservice.py)
mkapk() { python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import test_patch_mifiservice as t; t.make_apk(sys.argv[2], int(sys.argv[3]), **({} if sys.argv[4] == "ours" else {"dex": b"vendor"}))' \
  "$T_ROOT/nui-api/tests" "$W/device.apk" "$1" "$2"; }

t_only_our_update_is_ours() {
  # S9: install.sh (upgrade) and uninstall.sh treated any /data/app update at versionCode >= 1000 as ours
  TMPD="$W/tmpd"; mkdir -p "$TMPD"; PATCH="$T_ROOT/nui-api/mifiservice-patch"
  eq "$NUI_VC" 1001 "our versionCode, from build.sh"
  mkapk 1001 ours
  ok pkg_is_ours /data/app/com.mifiservice.hello-1.apk 1001     # no record yet: the patch marker decides
  mkapk 1001 vendor
  no pkg_is_ours /data/app/com.mifiservice.hello-1.apk 1001     # a vendor update at our versionCode
  eq "$OURS_WHY" "no com.mififorge.REPEATER in its code (not our patch)" "why"
  eq "$OURS_UNSURE" 0 "a definite no"
  mkapk 1500 ours
  no pkg_is_ours /data/app/com.mifiservice.hello-1.apk 1500     # >= 1000 used to be enough
  eq "$OURS_WHY" "versionCode 1500, ours is 1001" "why"
  no pkg_is_ours /system/priv-app/MifiService.apk 1001
}

t_install_record_follows_the_package() {
  TMPD="$W/tmpd"; mkdir -p "$TMPD"; PATCH="$T_ROOT/nui-api/mifiservice-patch"
  mkapk 1001 ours; pkg_set /data/app/com.mifiservice.hello-1.apk 1001
  ours_refresh
  has "$W/record" "^$(sha256sum "$W/device.apk" | cut -c1-64) "
  eq "$(sed -n 2p "$W/record")" 1001 "recorded versionCode"
  # the recorded hash alone identifies it (no pull, no python3 needed)
  : > "$W/install.log"
  ok pkg_is_ours /data/app/com.mifiservice.hello-1.apk 1001
  hasnt "$W/install.log" "adb pull"
  # replaced by a vendor update at our versionCode: not ours, and the record is dropped
  mkapk 1001 vendor
  no pkg_is_ours /data/app/com.mifiservice.hello-1.apk 1001
  ours_refresh
  ok [ ! -f "$W/record" ]
}

t_flaky_pull_after_install_still_records() {
  # S10 (PR #4 review): a failed second pull after a successful install left no record, hiding the page.
  # The APK this PC just installed is recognised by its hash.
  TMPD="$W/tmpd"; mkdir -p "$TMPD"; PATCH="$T_ROOT/nui-api/mifiservice-patch"
  mkapk 1001 ours; pkg_set /data/app/com.mifiservice.hello-1.apk 1001
  cp "$W/device.apk" "$TMPD/MifiService-nui.apk"; OURS_LOCAL="$TMPD/MifiService-nui.apk"
  touch "$W/pull_fails"
  ours_refresh
  eq "$(sed -n 2p "$W/record" 2>/dev/null)" 1001 "record written without a pull"
  hasnt "$W/install.out" "Couldn't write the install record"
  unset OURS_LOCAL
}

t_unreadable_copy_is_unsure() {
  # S10: an unreadable pulled copy proves nothing: unsure (keep the scripts), not "not ours"
  TMPD="$W/tmpd"; mkdir -p "$TMPD"; PATCH="$T_ROOT/nui-api/mifiservice-patch"
  printf 'garbage' > "$W/device.apk"; pkg_set /data/app/com.mifiservice.hello-1.apk 1001
  no pkg_is_ours /data/app/com.mifiservice.hello-1.apk 1001
  eq "$OURS_UNSURE" 1 "unsure, not a definite no"
  echo "rec 1001" > "$W/record"; ours_refresh
  ok [ -f "$W/record" ]                                           # unsure: the record is left alone
}

for t in t_fresh_rollback_with_broken_ui t_upgrade_rollback_with_broken_ui t_rollback_after_plain_stop_left_ui_only_recovery \
         t_rollback_refused_reports_truthfully t_rollback_failure_is_reported \
         t_checkpoints_are_named_by_hash_and_kept t_checkpoint_refuses_a_bad_pull \
         t_only_our_update_is_ours t_install_record_follows_the_package \
         t_flaky_pull_after_install_still_records t_unreadable_copy_is_unsure; do
  case "$t" in *"$ONLY"*) t_run "${t#t_}" "$t" ;; esac
done
echo
echo "install-lib.sh: $TPASS passed, $TFAIL failed  (fake device worlds kept in $T_RUNDIR)"
[ "$TFAIL" = 0 ]
