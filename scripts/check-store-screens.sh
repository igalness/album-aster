#!/bin/zsh
# M38-01: checks a folder of store screenshots (store/ of render-screens.sh's set "m38").
#
#   scripts/check-store-screens.sh ../pm/m38-screens/store
#
# listing/ must hold the App Store listing's ten files, in its order, and nothing else, each
# 2880 x 1800 pixels: the folder is dragged into App Store Connect as it is.
set -uo pipefail
store=${1:?"usage: check-store-screens.sh <store folder>"}
expected=(01-lens-page-zoom 02-stops-down 03-apertures 04-lenses-over-time 05-lens-page-prime
          06-my-gear 07-lenses-by-stops-down 08-years-by-camera 09-cameras-date-range 10-focal-lengths)
expected=("${expected[@]/%/.png}")
# Hidden files count too: they would be dragged along.
found=("$store"/listing/*(DN:t))
failed=0
if [[ "${(F)found}" == "${(F)expected}" ]]; then print "  ok   listing/ holds the ten, in order, and nothing else"
else print "  FAIL listing/ holds ${#found}:\n${(F)found}"; failed=1; fi
for file in "${found[@]}"; do
  size=$(sips -g pixelWidth -g pixelHeight "$store/listing/$file" 2>/dev/null | awk '/pixel/{printf "%s ", $2}')
  [[ $size == "2880 1800 " ]] || { print "  FAIL $file is $size"; failed=1; }
done
(( failed )) && { print "checkStoreScreens: FAIL"; exit 1; }
print "checkStoreScreens: PASS"
