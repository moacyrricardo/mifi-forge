#!/bin/sh
# Host tests for the repeater part of nui-api/cgi-bin/api (funcNos 3601-3605, the allowed origin).
#   busybox sh nui-api/tests/cgi_test.sh
# repeater.sh, pm and dumpsys are stubs; the CGI runs under busybox sh with a minted session token.
REAL_BB=$(command -v busybox)
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CGI="$ROOT/nui-api/cgi-bin/api"
P=0; F=0
W=$(mktemp -d "${TMPDIR:-/tmp}/nui-cgi.XXXXXX")
mkdir -p "$W/nui/bin" "$W/nui/run/repeater"
BOOT=$(cat /proc/sys/kernel/random/boot_id); UP=$(awk '{print int($1)}' /proc/uptime)
echo "tok123 10.0.0.5 $((UP + 3600)) $BOOT" > "$W/nui/run/tokens"
# repeater.sh stub: records its arguments and what arrived on stdin, answers from $W/answer
cat > "$W/nui/bin/repeater.sh" <<'X'
printf '%s\n' "$*" > "$W/args"; cat > "$W/stdin"
case "$1" in
  status) cat "$W/status" ;;
  scan) cat "$W/scan" ;;
  *) cat "$W/answer" ;;
esac
X
printf '#!/bin/sh\necho package:/data/app/com.mifiservice.hello-1.apk\n' > "$W/pm"
printf '#!/bin/sh\necho "    versionCode=1001 targetSdk=19"\n' > "$W/dumpsys"
chmod 755 "$W/pm" "$W/dumpsys"
# the installed update, and install.sh's record of it (sha256 + path, then versionCode)
mkdir -p "$W/apk/data/app"; echo "our patched app" > "$W/apk/data/app/com.mifiservice.hello-1.apk"
{ sha256sum "$W/apk/data/app/com.mifiservice.hello-1.apk"; echo 1001; } > "$W/nui/run/mifiservice.sha256"
export W NUI_TEST_ROOT="$W/nui" NUI_TEST_BB="$REAL_BB" NUI_TEST_SH="$REAL_BB sh" NUI_TEST_PM="$W/pm" NUI_TEST_DUMPSYS="$W/dumpsys" NUI_TEST_APKROOT="$W/apk"

call() { # call <json body> -> the reply (headers + body)
  CONTENT_LENGTH=$(printf '%s' "$1" | wc -c) REMOTE_ADDR=10.0.0.5 "$REAL_BB" sh "$CGI" <<EOF
$1
EOF
}
check() { # check <name> <reply> <grep pattern>
  if printf '%s' "$2" | grep -q -- "$3"; then P=$((P+1)); echo "  ok   $1"; else F=$((F+1)); echo "  FAIL $1: wanted /$3/ in: $(printf '%s' "$2" | tail -1)"; fi
}

check_not() { if printf '%s' "$2" | grep -q -- "$3"; then F=$((F+1)); echo "  FAIL $1: found /$3/"; else P=$((P+1)); echo "  ok   $1"; fi; }

r=$(call '{"funcNo":3605,"token":"tok123"}')
check "origin defaults to 192.168.100.1" "$r" "Access-Control-Allow-Origin: http://192.168.100.1"
echo 192.168.104 > "$W/nui/run/repeater/lan"
printf 'mode=wifi_backup\nnetwork=486f6d654e6574\nactive=wifi\nup_signal=-62\nlan_address=192.168.104.1\nresult=code=ok at=1\nrecovery=failed\nresume_blocked=recovery_failed\ncleanup=r2b\nhold=0\nguard_state=failclosed\nclients=1\n' > "$W/status"
r=$(call '{"funcNo":3605,"token":"tok123"}')
check "origin follows run/repeater/lan" "$r" "Access-Control-Allow-Origin: http://192.168.104.1"
check "3605 decodes the hex SSID" "$r" '"network":"HomeNet"'
check "3605 reports lan_address and result" "$r" '"lan_address":"192.168.104.1","result":"code=ok at=1"'
check "3605 repeater_installed from the device" "$r" '"repeater_installed":true'
check "3605 reports recovery and resume_blocked (S3)" "$r" '"recovery":"failed","cleanup":"r2b","resume_blocked":"recovery_failed"'
check "3605 reports guard_state (S5)" "$r" '"guard_state":"failclosed"'
printf '#!/bin/sh\necho package:/system/priv-app/MifiService.apk\n' > "$W/pm"
r=$(call '{"funcNo":3605,"token":"tok123"}')
check "3605 without our update: repeater_installed false" "$r" '"repeater_installed":false'
r=$(call '{"funcNo":3604,"token":"tok123","mode":"wifi"}')
check "3604 refused when the repeater isn't installed" "$r" '"unavailable":true'
printf '#!/bin/sh\necho package:/data/app/com.mifiservice.hello-1.apk\n' > "$W/pm"
# S9: an update at a high versionCode is not ours unless it is the very APK install.sh recorded
echo "a vendor update" > "$W/apk/data/app/com.mifiservice.hello-1.apk"
r=$(call '{"funcNo":3605,"token":"tok123"}')
check "3605 another update (hash differs): repeater_installed false" "$r" '"repeater_installed":false'
echo "our patched app" > "$W/apk/data/app/com.mifiservice.hello-1.apk"
printf '#!/bin/sh\necho "    versionCode=1002 targetSdk=19"\n' > "$W/dumpsys"
r=$(call '{"funcNo":3605,"token":"tok123"}')
check "3605 versionCode other than recorded: repeater_installed false" "$r" '"repeater_installed":false'
printf '#!/bin/sh\necho "    versionCode=1001 targetSdk=19"\n' > "$W/dumpsys"
mv "$W/nui/run/mifiservice.sha256" "$W/rec.saved"
r=$(call '{"funcNo":3605,"token":"tok123"}')
check "3605 without an install record: repeater_installed false" "$r" '"repeater_installed":false'
mv "$W/rec.saved" "$W/nui/run/mifiservice.sha256"
r=$(call '{"funcNo":3605,"token":"tok123"}')
check "3605 the recorded update: repeater_installed true" "$r" '"repeater_installed":true'

echo switching > "$W/answer"
r=$(call '{"funcNo":3602,"token":"tok123","ssid":"Home \"Net\"","password":"pa ss\\word9","hidden":0,"mode":"wifi"}')
check "3602 answers switching" "$r" '"state":"switching"'
check "3602 passes the SSID as one argument" "$(cat "$W/args")" '^request join 0 wifi Home "Net"$'
check "3602 sends the password on stdin, decoded" "$(cat "$W/stdin")" '^pa ss\\word9$'
check_not "3602 keeps the password off the command line" "$(cat "$W/args")" 'word9'
r=$(call '{"funcNo":3602,"token":"tok123","ssid":"X","password":"short"}')
check "3602 rejects a short password" "$r" 'Password must be 8 to 63'
r=$(call '{"funcNo":3602,"token":"tok123","ssid":"012345678901234567890123456789012","password":"longenough"}')
check "3602 rejects a 33-byte SSID" "$r" 'bad ssid'
r=$(call '{"funcNo":3602,"token":"tok123","ssid":"A\\u0000B","password":"longenough"}')
check "3602 refuses \\u escapes" "$r" 'bad ssid'
r=$(call '{"funcNo":3602,"token":"tok123","ssid":"X","password":"longenough","mode":"bogus"}')
check "3602 rejects a bad mode" "$r" 'bad mode'
echo busy_upgrade > "$W/answer"
r=$(call '{"funcNo":3604,"token":"tok123","mode":"4g"}')
check "busy_upgrade maps to flag 0 + busy_upgrade" "$r" '"flag":"0","error_info":"An update is being installed","busy_upgrade":true'
echo busy > "$W/answer"
r=$(call '{"funcNo":3603,"token":"tok123","ssid":"HomeNet"}')
check "busy maps to busy:true" "$r" '"busy":true'
check "3603 passes the SSID" "$(cat "$W/args")" '^request forget HomeNet$'
r=$(call '{"funcNo":3604,"token":"tok123","mode":"5g"}')
check "3604 validates the mode" "$r" 'bad mode'
printf '486f6d654e6574\t-62\t2437\twpa2\n4669766547\t-70\t5180\twpa2\n436f7270\t-80\t2412\tenterprise\n' > "$W/scan"
r=$(call '{"funcNo":3601,"token":"tok123"}')
check "3601 lists networks with channel" "$r" '{"ssid":"HomeNet","signal":-62,"channel":6,"security":"wpa2","supported":true,"reason":""}'
check "3601 marks 5 GHz unsupported" "$r" '"supported":false,"reason":"5 GHz"'
check "3601 marks enterprise unsupported" "$r" '"reason":"Enterprise (802.1X)"'
echo unavailable > "$W/scan"
r=$(call '{"funcNo":3601,"token":"tok123"}')
check "3601 says when scanning isn't available" "$r" '"available":false'
r=$(call '{"funcNo":3605,"token":"bad"}')
check "token gate still applies" "$r" '"auth_required":true'

echo
echo "cgi-bin/api: $P passed, $F failed  (scratch dir kept: $W)"
[ "$F" = 0 ]
