#!/bin/sh
# Runs every host-side test of the sidecar and the Wi-Fi repeater (spec 001). Nothing touches a device.
#   sh nui-api/tests/run.sh
# Needs: busybox, util-linux flock, python3. (The UI has its own: node newui/tools/smoke.mjs.)
# Each test run leaves its fake-device directories under $TMPDIR (default /tmp) and prints where.
cd "$(dirname "$0")/../.."
fail=0
echo "== static: shell syntax (busybox sh -n / bash -n)"
for f in nui-api/bin/*.sh nui-api/heal.sh nui-api/cgi-bin/api nui-api/wifi-tools/build.sh nui-api/mifiservice-patch/build.sh; do
  busybox sh -n "$f" || { echo "  syntax error: $f"; fail=1; }
done
for f in install.sh uninstall.sh nui-api/install-lib.sh; do bash -n "$f" || { echo "  syntax error: $f"; fail=1; }; done
[ $fail = 0 ] && echo "  ok"
echo "== static: wifi-tools pins and .config"
sh nui-api/wifi-tools/build.sh --check || fail=1
echo "== patch-mifiservice.py (synthetic smali fixture)"
python3 nui-api/tests/test_patch_mifiservice.py 2>&1 | tail -3; python3 nui-api/tests/test_patch_mifiservice.py >/dev/null 2>&1 || fail=1
echo "== repeater.sh (stubbed device)"
L="${TMPDIR:-/tmp}/nui-repeater-test.$$.log"
busybox sh nui-api/tests/repeater_test.sh > "$L" 2>&1 || fail=1
grep -v '^Terminated$' "$L"    # "Terminated": busybox timeout ending a deliberately slow stub, expected
echo "== install.sh repeater steps (install-lib.sh, stubbed device)"
L="${TMPDIR:-/tmp}/nui-install-test.$$.log"
bash nui-api/tests/install_test.sh > "$L" 2>&1 || fail=1
grep -v '^Terminated$' "$L"
echo "== cgi-bin/api 3601-3605"
busybox sh nui-api/tests/cgi_test.sh || fail=1
exit $fail
