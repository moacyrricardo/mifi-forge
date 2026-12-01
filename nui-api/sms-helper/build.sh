#!/bin/sh
# Builds nui-sms.dex (the SMS send helper run by nui-api funcNo 3404) on the host.
# Needs: a JDK (javac) and dx, from the Debian/Ubuntu package dalvik-exchange
#   sudo apt install -y dalvik-exchange
# Output: build/nui-sms.dex  (DEX 035, which Android 4.4 Dalvik requires)
# Deploy (device session): adb push build/nui-sms.dex /data/local/nui/bin/nui-sms.dex
set -e
cd "$(dirname "$0")"
DX=$(command -v dalvik-exchange || command -v dx) || { echo "dx not found: sudo apt install -y dalvik-exchange" >&2; exit 1; }
rm -rf build && mkdir -p build/classes
# Java 8 bytecode, no lambdas: dx accepts it, and the code only uses reflection (no android.jar needed).
javac --release 8 -Xlint:-options -d build/classes NuiSmsSend.java
"$DX" --dex --min-sdk-version=19 --output=build/nui-sms.dex build/classes
magic=$(head -c 8 build/nui-sms.dex | od -An -c | tr -d ' ')
[ "$magic" = 'dex\n035\0' ] || { echo "unexpected DEX header: $magic (Android 4.4 needs 035)" >&2; exit 1; }
echo "built build/nui-sms.dex ($(wc -c < build/nui-sms.dex) bytes, DEX 035)"
