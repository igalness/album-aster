#!/bin/zsh
# Renders the review screenshots from the app's own store to PNG files.
#
#   scripts/render-screens.sh [output folder]     (default: ../pm/m2-screens)
#
# Builds the Debug app and launches it with -renderScreens. The sandboxed app
# may only write inside its container, so it prints each PNG as one line
# "ASTER-PNG <name> <base64>" and this script writes the files. Statistics
# come from whatever library the app has scanned; scan one in the app first.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-../pm/m2-screens}
mkdir -p "$out"
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster -configuration Debug -derivedDataPath build build \
  | grep -E " error:|BUILD (SUCCEEDED|FAILED)"
"build/Build/Products/Debug/Album Aster.app/Contents/MacOS/Album Aster" -renderScreens 2>/dev/null | python3 -c '
import base64, os, sys
out, count = sys.argv[1], 0
for line in sys.stdin:
    if line.startswith("ASTER-PNG "):
        _, name, data = line.rstrip("\n").split(" ", 2)
        with open(os.path.join(out, name + ".png"), "wb") as f:
            f.write(base64.b64decode(data))
        count += 1
print(f"{count} screens written to {out}")
if count == 0:
    sys.exit("no screens rendered")' "$out"
