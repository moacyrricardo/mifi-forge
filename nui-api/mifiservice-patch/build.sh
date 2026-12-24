#!/bin/sh
# Builds the patched MifiService update for the Wi-Fi repeater (spec 001 §2), on the PC.
#
#   build.sh --apk <stock MifiService.apk> [--out <file>] [--keys <dir>] [--version-code N]
#   build.sh --verify-stock <apk>      only check the stock APK (MD5 + AOSP platform signer)
#   build.sh --tools                   only check the host tools (java 17+, jarsigner; apktool is fetched)
#   build.sh --verify-ours <apk> [--no-signer]
#                                      check that an APK is our patched vendor app: non-empty, versionCode
#                                      exactly $NUI_VERSION_CODE, the patch's broadcast in its code and (unless
#                                      --no-signer) the AOSP platform signer. Needs python3 (+ keytool).
#   build.sh --print-version-code      print the versionCode our builds carry
#
# The stock APK is never in git and never shipped: install.sh pulls it from the device
# (adb pull /system/priv-app/MifiService.apk) and patches it on the PC at install time.
# Signing uses the PUBLIC AOSP platform test key, the same key the stock app is signed with.
# Pass --keys <dir> containing platform.pk8 + platform.x509.pem, or let this script fetch them from
# AOSP (pinned by SHA-256 and by certificate fingerprint). apktool 3.0.3 is fetched pinned too.
# Exit codes: 0 built/ok, 3 a host tool is missing, 4 the stock APK doesn't check out, 2 anything else.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
CACHE="$HERE/.cache"
STOCK_MD5=3d6e6dd3d13f945d073d42ee7dddb8d0
CERT_SHA256=C8:A2:E9:BC:CF:59:7C:2F:B6:DC:66:BE:E2:93:FC:13:F2:FC:47:EC:77:BC:6B:2B:0D:52:C1:1F:51:19:2A:B8
APKTOOL_VER=3.0.3
APKTOOL_URL=https://github.com/iBotPeaches/Apktool/releases/download/v$APKTOOL_VER/apktool_$APKTOOL_VER.jar
APKTOOL_SHA=dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423   # GitHub release asset digest
AOSP_KEYS=https://android.googlesource.com/platform/build/+/refs/tags/android-4.4.4_r1/target/product/security
PK8_SHA=1ad8ef556870edb70f69a9d3c112544c07de5162ba440d84d33f8bb0c5962875

die()  { echo "mifiservice-patch: $*" >&2; exit "${2:-2}"; }

tools() {
  command -v java >/dev/null || die "java not found (JDK 17 or newer is needed for apktool 3.x; it is never installed for you)" 3
  v=$(java -version 2>&1 | sed -n 's/.*version "\([0-9][0-9]*\).*/\1/p' | head -1)
  [ "${v:-0}" -ge 17 ] 2>/dev/null || die "java ${v:-?} is too old (need 17+)" 3
  command -v jarsigner >/dev/null || die "jarsigner not found (part of the JDK)" 3
  command -v keytool >/dev/null || die "keytool not found (part of the JDK)" 3
  command -v openssl >/dev/null || die "openssl not found" 3
  command -v python3 >/dev/null || die "python3 not found" 3
}

cert_of() { # SHA-256 fingerprint of the first signer of an APK
  keytool -printcert -jarfile "$1" 2>/dev/null | sed -n 's/^[[:space:]]*SHA256: *//p' | head -1
}

verify_stock() {
  [ -f "$1" ] || die "no such APK: $1" 4
  m=$(md5sum "$1" | cut -c1-32)
  [ "$m" = "$STOCK_MD5" ] || die "stock APK MD5 is $m, expected $STOCK_MD5 (not the firmware this patch targets)" 4
  c=$(cert_of "$1")
  [ "$c" = "$CERT_SHA256" ] || die "stock APK signer is '$c', expected the AOSP platform test key" 4
}

fetch() { # fetch <url> <sha256> <dest> [base64]
  if [ ! -f "$3" ]; then
    curl -fsSL --retry 2 -o "$3.part" "$1" || die "download failed: $1"
    [ "${4:-}" = base64 ] && { base64 -d "$3.part" > "$3.dec" && mv "$3.dec" "$3.part"; }
    mv "$3.part" "$3"
  fi
  echo "$2  $3" | sha256sum -c --quiet - || { mv "$3" "$3.bad"; die "checksum mismatch: $3"; }
}

# Our patched app's versionCode: the one value install.sh, uninstall.sh and the device-side checks
# accept as ours (with the patch marker or the recorded APK hash; spec 001 §2, §7).
NUI_VERSION_CODE=1001

verify_ours() { # verify_ours <apk> [--no-signer]
  [ -s "$1" ] || die "$1 is missing or empty" 4
  command -v python3 >/dev/null || die "python3 not found" 3
  why=$(python3 "$HERE/axml-versioncode.py" --ours "$1" "$NUI_VERSION_CODE") || die "${why#axml-versioncode: }" 4
  [ "${2:-}" = --no-signer ] && return 0
  command -v keytool >/dev/null || die "keytool not found (part of the JDK)" 3
  c=$(cert_of "$1")
  [ "$c" = "$CERT_SHA256" ] || die "signer is '$c', expected the AOSP platform test key" 4
}

APK=""; OUT="$HERE/build/MifiService-nui.apk"; KEYS=""; VC=$NUI_VERSION_CODE
while [ $# -gt 0 ]; do
  case "$1" in
    --apk) APK=$2; shift ;;
    --out) OUT=$2; shift ;;
    --keys) KEYS=$2; shift ;;
    --version-code) VC=$2; shift ;;
    --verify-stock) verify_stock "$2"; echo "mifiservice-patch: stock APK checks out"; exit 0 ;;
    --tools) tools; echo "mifiservice-patch: host tools present"; exit 0 ;;
    --verify-ours) verify_ours "$2" "${3:-}"; echo "mifiservice-patch: our patched vendor app (versionCode $NUI_VERSION_CODE)"; exit 0 ;;
    --print-version-code) echo "$NUI_VERSION_CODE"; exit 0 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done
[ -n "$APK" ] || die "--apk is required"
tools
verify_stock "$APK"
mkdir -p "$CACHE" "$(dirname "$OUT")"

APKTOOL="$CACHE/apktool_$APKTOOL_VER.jar"
fetch "$APKTOOL_URL" "$APKTOOL_SHA" "$APKTOOL"

if [ -z "$KEYS" ]; then
  KEYS="$CACHE/aosp-keys"; mkdir -p "$KEYS"
  fetch "$AOSP_KEYS/platform.pk8?format=TEXT" "$PK8_SHA" "$KEYS/platform.pk8" base64
  [ -f "$KEYS/platform.x509.pem" ] || { curl -fsSL -o "$KEYS/x509.b64" "$AOSP_KEYS/platform.x509.pem?format=TEXT" \
      && base64 -d "$KEYS/x509.b64" > "$KEYS/platform.x509.pem" && rm -f "$KEYS/x509.b64"; } || die "download failed: platform.x509.pem"
fi
[ -f "$KEYS/platform.pk8" ] && [ -f "$KEYS/platform.x509.pem" ] || die "$KEYS needs platform.pk8 and platform.x509.pem"
fp=$(openssl x509 -in "$KEYS/platform.x509.pem" -noout -fingerprint -sha256 | sed 's/^.*=//')
[ "$fp" = "$CERT_SHA256" ] || die "platform.x509.pem is not the AOSP platform test certificate ($fp)"

WORK="$CACHE/work"   # reused: apktool -f overwrites the tree on every run
umask 077
mkdir -p "$WORK"
# -r keeps resources and the manifest binary (apktool 3.x has no --force-manifest), so the smali edits
# go through apktool and the versionCode is raised afterwards in the binary manifest itself.
java -jar "$APKTOOL" d -q -r -f -o "$WORK/tree" "$APK"
python3 "$HERE/patch-mifiservice.py" "$WORK/tree" --version-code "$VC"
java -jar "$APKTOOL" b -q -o "$WORK/unsigned.apk" "$WORK/tree"
python3 "$HERE/axml-versioncode.py" "$WORK/unsigned.apk" "$VC"

# jarsigner wants a keystore: wrap the pk8 key + certificate in a throwaway PKCS#12.
openssl pkcs8 -inform DER -nocrypt -in "$KEYS/platform.pk8" -out "$WORK/key.pem"
openssl pkcs12 -export -in "$KEYS/platform.x509.pem" -inkey "$WORK/key.pem" -name platform \
  -passout pass:android -out "$WORK/platform.p12"
# SHA-256 v1 signature: JDK 25 refuses SHA-1, and Android 4.4 accepts SHA-256 v1 signatures.
jarsigner -keystore "$WORK/platform.p12" -storetype PKCS12 -storepass android \
  -digestalg SHA-256 -sigalg SHA256withRSA -signedjar "$WORK/signed.apk" "$WORK/unsigned.apk" platform >/dev/null
if command -v zipalign >/dev/null; then zipalign -f 4 "$WORK/signed.apk" "$OUT"; else cp "$WORK/signed.apk" "$OUT"; fi
[ "$(cert_of "$OUT")" = "$CERT_SHA256" ] || die "the built APK is not signed with the platform key"
rm -f "$WORK/key.pem" "$WORK/platform.p12"
echo "mifiservice-patch: built $OUT (versionCode $VC)"
