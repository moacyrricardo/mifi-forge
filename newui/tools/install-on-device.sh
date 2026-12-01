#!/system/bin/sh
# Runs ON the MF800 (Android 4.4 mksh + toolbox), as root. Installs the staged new UI from
# $S into the Jetty docroot $J. See README "Deploy to the device".
#
# Safety properties:
#  - Stock index.html/main.html are backed up to *.stock once; a second run never overwrites them.
#  - Every file is copied to <name>.new, given 1000:1000 + 0600, and only then mv'd into place
#    (atomic rename on the same filesystem). A served file is never root-owned/unreadable.
#  - index.html and main.html are replaced LAST: if anything fails earlier (set -e), the stock UI
#    is still what Jetty serves.
#  - toolbox chown has no -R, so every path is chowned explicitly.
# Env overrides (for testing off-device): J, S, CHOWN (e.g. CHOWN=: to skip chown).
set -e
J=${J:-/data/data/com.mifiservice.hello/files/jetty}
S=${S:-/data/local/tmp/nui}
CHOWN=${CHOWN:-chown}

[ -f "$J/index.html" ] || { echo "no docroot at $J" >&2; exit 1; }
[ -f "$S/index.html" ] && [ -f "$S/main.html" ] && [ -f "$S/css/nui.css" ] && [ -f "$S/js/nui/app.js" ] || { echo "staging at $S incomplete" >&2; exit 1; }

for f in index.html main.html; do
  if [ ! -f "$J/$f.stock" ]; then
    cp "$J/$f" "$J/$f.stock.new"
    $CHOWN 1000:1000 "$J/$f.stock.new"; chmod 600 "$J/$f.stock.new"
    mv "$J/$f.stock.new" "$J/$f.stock"
    echo "backed up $f -> $f.stock"
  fi
done

mkdir -p "$J/js/nui"
$CHOWN 1000:1000 "$J/js/nui"; chmod 700 "$J/js/nui"

put() {  # put <relative path>
  cp "$S/$1" "$J/$1.new"
  $CHOWN 1000:1000 "$J/$1.new"
  chmod 600 "$J/$1.new"
  mv "$J/$1.new" "$J/$1"
  echo "installed $1"
}

put css/nui.css
for p in "$S"/js/nui/*.js; do put "js/nui/${p##*/}"; done
put main.html
put index.html     # last: from here on Jetty serves the new UI
echo "done. open http://192.168.100.1/  (rollback: sh $S/rollback-on-device.sh)"
