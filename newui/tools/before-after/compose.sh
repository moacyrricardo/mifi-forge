#!/bin/bash
# Builds docs/media/before-after.gif from the screenshots taken by capture.mjs.
# Usage (from this folder): node capture.mjs ./shots && bash compose.sh && magick -delay 220 frames/00.png -delay 320 frames/0[1-6].png -loop 0 -resize 640x +dither -colors 256 -layers Optimize ../../../docs/media/before-after.gif
# Needs ImageMagick 7, Noto Sans, Node >= 22, Chromium, and the local (git-ignored) stock UI snapshot in webui-backup/.
set -e
S=shots; F=frames; rm -rf $F; mkdir -p $F
B=$(fc-match 'Noto Sans:bold' -f '%{file}'); R=$(fc-match 'Noto Sans' -f '%{file}')
BG='#f3f4f6'; INK='#111827'; MUTED='#6b7280'; RED='#b91c1c'; GREEN='#15803d'
# panel <img> <w> <h> <label> <color> <out>
panel() {
  magick "$1" -resize "${2}x${3}" -bordercolor '#d1d5db' -border 1 \
    \( -size "$(( $2 + 2 ))x34" xc:$BG -font "$B" -pointsize 17 -fill "$5" -gravity center -annotate +0+0 "$4" \) \
    +swap -background $BG -gravity center -append "$6"
}
# frame <title> <left-img> <right-img> <w> <h> <out>   (side by side)
frame() {
  panel "$2" $4 $5 "${7:-BEFORE · stock firmware}" $RED /tmp/l.$$.png
  panel "$3" $4 $5 "AFTER · mifi-forge" $GREEN /tmp/r.$$.png
  magick -background $BG /tmp/l.$$.png /tmp/r.$$.png -gravity center +smush 28 +repage /tmp/p.$$.png
  W=$(magick identify -format %w /tmp/p.$$.png)
  magick -size $(( W + 40 ))x60 xc:$BG -font "$B" -pointsize 22 -fill $INK -gravity center -annotate +0+4 "$1" /tmp/t.$$.png
  magick -background $BG /tmp/t.$$.png /tmp/p.$$.png -gravity center -append -bordercolor $BG -border 0x14 +repage "$6"
  rm -f /tmp/l.$$.png /tmp/r.$$.png /tmp/p.$$.png /tmp/t.$$.png
}
frame "Phone · sign in"          $S/m-stock-login.png $S/m-new-login.png 330 714 $F/01.png
frame "Phone · overview"         $S/m-stock-home.png  $S/m-new-home.png  330 714 $F/02.png
frame "Phone · Wi-Fi settings"   $S/m-stock-wifi.png  $S/m-new-wifi.png  330 714 $F/03.png
frame "Phone · new: connected devices & access control" $S/m-stock-home.png $S/m-new-devices.png 330 714 $F/04.png "BEFORE · no such page"
frame "Phone · new: SMS inbox (root sidecar)"           $S/m-stock-home.png $S/m-new-sms.png     330 714 $F/05.png "BEFORE · no SMS at all"
# desktop: stacked, same canvas width as phone frames
W=$(magick identify -format %w $F/01.png); H=$(magick identify -format %h $F/01.png)
panel $S/d-stock-home.png 560 350 "BEFORE · stock firmware" $RED /tmp/dl.png
panel $S/d-new-home.png   560 350 "AFTER · mifi-forge"      $GREEN /tmp/dr.png
magick -size ${W}x60 xc:$BG -font "$B" -pointsize 22 -fill $INK -gravity center -annotate +0+4 "Desktop · overview" /tmp/dt.png
magick -background $BG /tmp/dt.png /tmp/dl.png /tmp/dr.png -gravity center -append -gravity north -extent ${W}x${H} +repage $F/06.png
# title card
magick -size ${W}x${H} xc:$BG -gravity center -font "$B" -pointsize 44 -fill $INK -annotate +0-60 "mifi-forge" \
  -font "$R" -pointsize 20 -fill $MUTED -annotate +0+0 "MSM8916 MF800 4G MiFi · Android 4.4.4" \
  -annotate +0+34 "stock web UI  >  responsive UI + root sidecar" \
  -pointsize 15 -annotate +0+90 "demo data · no flashing · fully reversible" $F/00.png
magick identify $F/*.png
