#!/bin/sh
# Cache busting for the device: Jetty on the MF800 sends no Cache-Control, so browsers keep running
# old js/css after a deploy. This tags every local script/stylesheet link in index.html and main.html
# with ?v=<hash of all js+css>, so any change yields new URLs. Run before deploying (idempotent).
set -e
cd "$(dirname "$0")/.."
V=$(cat css/nui.css js/nui/*.js | md5sum | cut -c1-8)
for f in index.html main.html; do
  sed -i -E "s#((src|href)=\"(js/nui/[a-z0-9-]+\\.js|css/nui\\.css))(\\?v=[0-9a-f]*)?\"#\\1?v=$V\"#g" "$f"
done
echo "stamped v=$V"
