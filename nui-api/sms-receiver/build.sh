#!/bin/sh
# Builds nui-smsrx.apk (incoming-SMS receiver for the MF800) on the host.
# Needs: a JDK (javac, keytool, jarsigner) and, from Debian/Ubuntu:
#   sudo apt install -y aapt dalvik-exchange      # dalvik-exchange pulls in android-23 android.jar
# Signing key: build/debug.keystore, created on first build (not committed). A different key means
# the app must be uninstalled before reinstalling: adb uninstall io.mififorge.smsrx
set -e
cd "$(dirname "$0")"
AJAR=${ANDROID_JAR:-/usr/lib/android-sdk/platforms/android-23/android.jar}
DX=$(command -v dalvik-exchange || command -v dx) || { echo "dx not found: sudo apt install -y dalvik-exchange" >&2; exit 1; }
command -v aapt >/dev/null || { echo "aapt not found: sudo apt install -y aapt" >&2; exit 1; }
[ -f "$AJAR" ] || { echo "android.jar not found at $AJAR (set ANDROID_JAR)" >&2; exit 1; }
KS=build/debug.keystore
mkdir -p build && rm -rf build/classes build/*.apk build/classes.dex && mkdir -p build/classes
[ -f "$KS" ] || keytool -genkeypair -keystore "$KS" -storepass android -keypass android -alias nui \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=mifi-forge nui-smsrx" >/dev/null 2>&1
javac --release 8 -Xlint:-options -cp "$AJAR" -d build/classes $(find src -name '*.java')
"$DX" --dex --min-sdk-version=19 --output=build/classes.dex build/classes
aapt package -f -M AndroidManifest.xml -I "$AJAR" -F build/unsigned.apk
( cd build && cp unsigned.apk nui-smsrx.apk && aapt add nui-smsrx.apk classes.dex >/dev/null )
jarsigner -keystore "$KS" -storepass android -keypass android -sigalg SHA256withRSA -digestalg SHA-256 \
  build/nui-smsrx.apk nui >/dev/null
jarsigner -verify build/nui-smsrx.apk >/dev/null && echo "built build/nui-smsrx.apk ($(wc -c < build/nui-smsrx.apk) bytes, signed)"
