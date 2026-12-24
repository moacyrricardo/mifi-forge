#!/bin/sh
# Builds the Wi-Fi uplink tools for the MF800 repeater (spec 001 §1): static 32-bit ARM binaries
#   build/iw  build/wpa_supplicant  build/wpa_cli  build/wpa_passphrase
# installed by install.sh to /data/local/nui/bin/ (heal.sh keeps them executable).
#
# Everything is pinned and verified before use: Zig by SHA-256 (from ziglang.org's index), iw and
# wpa_supplicant tarballs by SHA-256, libnl-tiny by full git commit id. Nothing is downloaded twice
# (cache: wifi-tools/.cache/, gitignored). Needs: curl, tar, xz, make, git, sha256sum.
#
#   nui-api/wifi-tools/build.sh            build everything into wifi-tools/build/
#   nui-api/wifi-tools/build.sh --check    only verify the pins and the .config, download nothing
#
# Proven combination (2026-12-22, on the device): Zig 0.17.1, target arm-linux-musleabihf with
# -mcpu=cortex_a7, libnl-tiny 40493a6, iw 6.17 (-DCONFIG_LIBNL20, NLLIBNAME=libnl-tiny),
# wpa_supplicant 2.11 with wpa_supplicant.config (no P2P/AP/WPS: not needed for this topology).
set -eu
cd "$(dirname "$0")"
HERE=$(pwd)
CACHE="$HERE/.cache"
OUT="$HERE/build"

ZIG_VER=0.17.1
# shasums from https://ziglang.org/download/index.json ("0.17.1")
ZIG_SHA_x86_64=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a
ZIG_SHA_aarch64=a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795
IW_VER=6.17
IW_URL=https://www.kernel.org/pub/software/network/iw/iw-$IW_VER.tar.xz
IW_SHA=7d182e498289ab39b257da6780d562e415377107f50358ee5b55b8cfe40b1e33   # matches kernel.org sha256sums.asc
WPA_VER=2.11
WPA_URL=https://w1.fi/releases/wpa_supplicant-$WPA_VER.tar.gz
WPA_SHA=912ea06f74e30a8e36fbb68064d6cdff218d8d591db0fc5d75dee6c81ac7fc0a
NLT_REPO=https://github.com/openwrt/libnl-tiny.git
NLT_COMMIT=40493a655d8caa2ccf5206dde1e733abe2920432

TARGET=arm-linux-musleabihf
MCPU=cortex_a7

die() { echo "wifi-tools: $*" >&2; exit 1; }

# fetch <url> <sha256> <file>: download into the cache once, verify every time.
fetch() {
  f="$CACHE/$3"
  if [ ! -f "$f" ]; then
    curl -fL --retry 2 -o "$f.part" "$1" || die "download failed: $1"
    mv "$f.part" "$f"
  fi
  echo "$2  $f" | sha256sum -c --quiet - || { mv "$f" "$f.bad"; die "checksum mismatch for $3 (moved to $3.bad)"; }
}

check_config() {
  for k in CONFIG_DRIVER_NL80211 CONFIG_LIBNL_TINY CONFIG_TLS CONFIG_INTERNAL_LIBTOMMATH CONFIG_CTRL_IFACE \
           CONFIG_BACKEND CONFIG_NO_RANDOM_POOL CONFIG_ELOOP_POLL CONFIG_IEEE80211W CONFIG_DEBUG_FILE; do
    grep -q "^$k=" wpa_supplicant.config || die "wpa_supplicant.config is missing $k"
  done
  for k in CONFIG_P2P CONFIG_AP CONFIG_WPS; do
    ! grep -q "^$k=y" wpa_supplicant.config || die "wpa_supplicant.config must not enable $k (spec 001 §1)"
  done
}

check_config
if [ "${1:-}" = --check ]; then
  for v in ZIG_SHA_x86_64 ZIG_SHA_aarch64 IW_SHA WPA_SHA; do
    eval "s=\$$v"; printf '%s' "$s" | grep -qE '^[0-9a-f]{64}$' || die "$v is not a sha256"
  done
  printf '%s' "$NLT_COMMIT" | grep -qE '^[0-9a-f]{40}$' || die "NLT_COMMIT is not a full commit id"
  echo "wifi-tools: pins and .config look right"
  exit 0
fi

for t in curl tar xz make git sha256sum; do command -v "$t" >/dev/null || die "$t not found"; done
mkdir -p "$CACHE" "$OUT"

# --- Zig (host toolchain) ---
case "$(uname -m)" in
  x86_64) ZA=x86_64; ZS=$ZIG_SHA_x86_64 ;;
  aarch64|arm64) ZA=aarch64; ZS=$ZIG_SHA_aarch64 ;;
  *) die "no pinned Zig for host $(uname -m)" ;;
esac
ZT=zig-$ZA-linux-$ZIG_VER
fetch "https://ziglang.org/download/$ZIG_VER/$ZT.tar.xz" "$ZS" "$ZT.tar.xz"
[ -x "$CACHE/$ZT/zig" ] || tar -C "$CACHE" -xJf "$CACHE/$ZT.tar.xz"
ZIG="$CACHE/$ZT/zig"
"$ZIG" version | grep -qx "$ZIG_VER" || die "unexpected zig version"

# Compiler wrappers: make passes CC/AR as single words.
mkdir -p "$CACHE/bin"
printf '#!/bin/sh\nexec "%s" cc -target %s -mcpu=%s "$@"\n' "$ZIG" "$TARGET" "$MCPU" > "$CACHE/bin/cc"
printf '#!/bin/sh\nexec "%s" ar "$@"\n' "$ZIG" > "$CACHE/bin/ar"
printf '#!/bin/sh\nexec "%s" ranlib "$@"\n' "$ZIG" > "$CACHE/bin/ranlib"
chmod 755 "$CACHE/bin/cc" "$CACHE/bin/ar" "$CACHE/bin/ranlib"
CC="$CACHE/bin/cc"; AR="$CACHE/bin/ar"; RANLIB="$CACHE/bin/ranlib"

# --- libnl-tiny (pinned commit; full libnl 3.12 needs bison/flex) ---
NLT="$CACHE/libnl-tiny"
[ -d "$NLT/.git" ] || git clone -q "$NLT_REPO" "$NLT"
git -C "$NLT" -c advice.detachedHead=false checkout -q "$NLT_COMMIT"
[ "$(git -C "$NLT" rev-parse HEAD)" = "$NLT_COMMIT" ] || die "libnl-tiny is not at the pinned commit"
( cd "$NLT"
  for c in attr cache cache_mngt error genl genl_ctrl genl_family genl_mngt handlers msg nl object socket unl; do
    "$CC" -Os -Iinclude -c "$c.c" -o "$c.o"
  done
  rm -f libnl-tiny.a; "$AR" rcs libnl-tiny.a ./*.o )

# --- iw ---
fetch "$IW_URL" "$IW_SHA" "iw-$IW_VER.tar.xz"
IWD="$CACHE/iw-$IW_VER"; [ -d "$IWD" ] || tar -C "$CACHE" -xJf "$CACHE/iw-$IW_VER.tar.xz"
make -C "$IWD" clean >/dev/null 2>&1 || true
make -C "$IWD" CC="$CC" NO_PKG_CONFIG=1 NLLIBNAME=libnl-tiny \
  CFLAGS="-Os -DCONFIG_LIBNL20 -D_GNU_SOURCE -I$NLT/include" LDFLAGS="-static -L$NLT" LIBS="-lnl-tiny" iw
cp "$IWD/iw" "$OUT/iw"

# --- wpa_supplicant, wpa_cli, wpa_passphrase ---
fetch "$WPA_URL" "$WPA_SHA" "wpa_supplicant-$WPA_VER.tar.gz"
WD="$CACHE/wpa_supplicant-$WPA_VER"; [ -d "$WD" ] || tar -C "$CACHE" -xzf "$CACHE/wpa_supplicant-$WPA_VER.tar.gz"
# wpa_passphrase 2.11 exits when stdin isn't a terminal (tcgetattr fails), so repeater.sh couldn't
# pipe the password in and would have to put it on the command line, which spec 001 forbids
# (observed on the device, 2026-12-24). Patch: when there is no terminal, treat echo as off and read
# stdin anyway. Idempotent: the pattern only matches the unpatched line.
WPP="$WD/wpa_supplicant/wpa_passphrase.c"
sed -i 's/if (tcgetattr(STDIN_FILENO, &term) < 0) {/if (tcgetattr(STDIN_FILENO, \&term) < 0 \&\& (memset(\&term, 0, sizeof(term)), 0)) {/' "$WPP"
grep -q 'memset(&term, 0, sizeof(term))' "$WPP" || die "wpa_passphrase.c: the no-tty patch did not apply"
cp wpa_supplicant.config "$WD/wpa_supplicant/.config"
make -C "$WD/wpa_supplicant" clean >/dev/null 2>&1 || true
# CFLAGS/LDFLAGS through the ENVIRONMENT, not the make command line: on the command line they
# override the Makefile's own "CFLAGS += -I..." include paths and the build breaks.
CFLAGS="-Os -D_GNU_SOURCE -I$NLT/include" LDFLAGS="-static -L$NLT" \
  make -C "$WD/wpa_supplicant" CC="$CC" AR="$AR" RANLIB="$RANLIB" wpa_supplicant wpa_cli wpa_passphrase
for b in wpa_supplicant wpa_cli wpa_passphrase; do cp "$WD/wpa_supplicant/$b" "$OUT/$b"; done

# --- sanity: static ARM EABI executables, and checksums for the release ---
for b in iw wpa_supplicant wpa_cli wpa_passphrase; do
  head -c 20 "$OUT/$b" | od -An -tx1 | tr -d ' \n' | grep -q '^7f454c46010101' || die "$b is not a 32-bit little-endian ELF"
done
( cd "$OUT" && sha256sum iw wpa_supplicant wpa_cli wpa_passphrase > SHA256SUMS )
echo "wifi-tools: built $(cd "$OUT" && echo iw wpa_supplicant wpa_cli wpa_passphrase) into $OUT"
