#!/bin/zsh
# Renders the review screenshots from the app's own store to PNG files.
#
#   scripts/render-screens.sh [output folder] [m14]   (default: ../pm/m2-screens)
#
# With "m40" it renders the message for a store that cannot be opened and a source
# being removed while another scans (1.6.1), at the minimum window and at 1280 x 820.
#
# With "m38b" it renders lens pages for their names, one line first (1.6.0), at the
# minimum window, at 1280 x 820 and at 1440 x 900, from in-memory stores only.
#
# With "m38" it renders the 1.6.0 store screenshots from the sample: the App Store listing's
# ten, in its order (store/listing/), and the others with the lens cards (store/extra/); then
# checks the ten with check-store-screens.sh.
#
# With "m37" it renders a zoom's, a prime's and a phone lens's pages and the lens
# cards (1.6.0), from in-memory stores only.
#
# With "m36" it renders the lens page (1.6.0), from in-memory stores only (the
# sample, the large invented store and invented crowded lenses), at 2880 x 1800
# and at the minimum window: the page of a zoom, a prime, a phone's lens, the
# longest name, a range of months, a range without the lens (page/); the Lenses
# list before a page and after Back (back/); and Cameras split by Stops down
# with its share card (cameras-by-stops-down/).
#
# With "m34" it renders the 1.5.0 store screenshots at 2880 x 1800 (store/):
# the fifteen of 1.4.0 as 1.5.0 draws them, then 16-apertures, 17-stops-down,
# 18-stops-down-zoom, 19-lenses-by-stops-down and 20-stops-down-over-time, from
# the sample; and the M34 review fixes (fixes/), at both sizes.
#
# With "m33" it renders Stops down (1.5.0), from in-memory stores only (the
# sample and invented lenses), at 2880 x 1800 and at the minimum window:
# tab 04 with its five views (lenses-tab/); Stops down as Bars and Over time
# with all lenses, a prime, a zoom and a phone's lens, one lens per origin of
# its maximum, the line and the rescan note (stops-down/); Lenses and Years
# split by Stops down (split/); the cards (cards/); Apertures on the sample.
#
# With "m32" it renders the Lenses tab and Apertures (1.5.0), from in-memory
# stores only (the sample, the test fixture and invented apertures), at
# 2880 x 1800 and at the minimum window (minimum-window/): tab 04 on each of
# its views with the row under the strip, and Brands without it (lenses-tab/);
# Apertures as Bars and as Over time with all lenses, one lens and a phone's
# lens, and its list scrolled to its end (apertures/); Apertures' share cards
# (cards/); and a saved view of Focal ranges as 1.4.0 stored it, opened (saved/).
#
# With "m30b" it renders the Take out today panel with long names, today fixed at
# 7 December 2026 and from in-memory stores only, at 2880 x 1800 and at the minimum
# window: the sample's zoom lens pick and an invented 45-character lens pick with
# "mostly" on its own line (gear/); the invented 10, 25 and 70-character lens picks,
# a camera with a short and with a long name, and a 127-character name cut in the
# middle (long-names/); and each "no pick" line at the minimum window (no-pick/).
#
# With "m30" it renders, today fixed at 7 December 2026 and from in-memory stores
# only, each at 2880 x 1800 and at the minimum window (minimum-window/): My gear
# right after two ticks where the second ranks first, a prime lens pick and a
# zoom lens pick (gear/); the strip with each of the nine places chosen, at the
# minimum window only (strip/); and the 1.4.0 store screenshots at 2880 x 1800
# (store/): the thirteen of 1.3.0 under their names, 14-my-gear (Mine with a lens
# pick, from the sample) and 15-smaller-items-open (Lenses opened, from the large
# invented store). Ticks are written only to each render's own settings.
#
# With "m29" it renders M29's screens, each at 2880 x 1800 and at the minimum
# window (minimum-window/), from in-memory stores only, today fixed at
# 7 December 2026: Cameras, Lenses and Cameras by Lens with Smaller items opened
# the way a click opens it (smaller/), from the large invented store; on the
# sample, My gear on Cameras with nothing ticked, on Lenses, on Mine with the
# pick marked, on Cameras ticked, a camera pick and a lens pick with their years
# and "mostly", Another stepped once, facts on two lines (an invented source with
# a long lens name), each state with no pick (gear/); and My gear on Lenses from
# the large invented store. Ticks are written only to each render's own settings.
#
# With "m28" it renders Smaller items and My gear (1.4.0), at 2880 x 1800 and
# at the minimum window (minimum-window/), from in-memory stores only, with
# today fixed at 7 December 2026: on the large invented store, Cameras, Lenses
# and Countries with the list's "Smaller items" closed and open (smaller/),
# Cameras by Lens and Lenses over time open, and an opened row hovered; on the
# sample, My gear on All found with nothing ticked, Mine with a pick, All found
# ticked, each no-pick line, and a source with no camera details (gear/), the
# strip's nine names on every one; and My gear on the large store at the
# minimum window. Ticks are written only to each render's own settings.
#
# With "m26" it renders hover at the minimum window (Cameras with a list row
# hovered, Cameras by Focal range with a segment hovered, Brands with a slice
# hovered), every Focal range screen and card of M25 again under its file name
# (focal-range/), the card with all nine ranges, the sheet's kept line with a
# split, and the store screenshots (store/): the nine of 1.2.0 and four of 1.3.0.
#
# With "m24" it renders the "m23" set again under the same file names, then
# Lenses over time with a range of three years, Years and Focal lengths with no
# switch, the list with span lines and strips, a hovered cell, the Over time
# share cards (cards/), and Lenses over time with the long lens names of the
# large invented store at the minimum window.
#
# With "m23" it renders Over time (M23-05): six statistics over time, Lenses over
# time with a range of 24 months or fewer, Cameras as Bars and the switch, at
# 2880 x 1800 and at the minimum window, from the sample; and Lenses and Cameras
# over time on the large invented store at the minimum window.
#
# With "m19" it renders every share card in the layout the app gives it
# (<output folder>/cards/; Years and Month in the tall panel, M19-02), and the
# split charts at 2880 x 1800 and at the minimum window, from the sample.
#
# With "m17" it renders the share cards again (M17-00), with layout B of four
# of them as card-…-b.png, and the store screenshots.
#
# With "m16" it renders the share cards at full size (2400 x 1800, in
# <output folder>/cards/), the Share image sheet and button, and the M16-01
# tile fixes, from the sample library and invented photos only.
#
# With "m14" it renders only the date range screens (band, ranges, Years by
# month, the empty state, every statistic with a range, a list scrolled to its
# end) into <output folder>, from the sample library and the app's store.
#
# Also renders the App Review screenshots into <output folder>/store/: five
# statistics of the built-in sample library only (Brands, Focal lengths,
# Cameras, Years, Countries), at
# 2880 x 1800 pixels in the default Cyan accent, with no personal data.
#
# Also renders <output folder>/minimum-window/ at the smallest window the app
# allows (1240 x 720 points): Focal lengths for every scanned source, all
# sources and the sample; Settings; the sources grid in every tile state (not
# connected, declined, scanning, scanned, needs iCloud details, sample, folder
# with a long name), from invented sources; the iCloud details button on
# the statistics screens; and statistics while a scan feeds them (a first scan
# filling in, a rescan, Apple Photos reading cameras) with the tiles of a first
# scan. Catches clipped labels, tiles that overflow and sections pushed below
# the fold.
#
# Builds the Debug app and launches it with -renderScreens. The sandboxed app
# may only write inside its container, so it prints each PNG as one line
# "ASTER-PNG <name> <base64>" and this script writes the files. M33-00b: the app
# runs isolated, on a throwaway store and settings, never the real store; the
# render sets draw from in-memory stores of their own (sets before M28 that drew
# the app's own library now draw the isolated store, which is empty).
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-../pm/m2-screens}
mkdir -p "$out"
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster -configuration Debug -derivedDataPath build build \
  | grep -E " error:|BUILD (SUCCEEDED|FAILED)"
"build/Build/Products/Debug/Album Aster.app/Contents/MacOS/Album Aster" -ApplePersistenceIgnoreState YES -isolated -renderScreens ${2:-} 2>"${RENDER_LOG:-/dev/null}" | python3 -c '
import base64, os, sys
out, count = sys.argv[1], 0
for line in sys.stdin:
    if line.startswith("ASTER-PNG "):
        _, name, data = line.rstrip("\n").split(" ", 2)
        path = os.path.join(out, name + ".png")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(base64.b64decode(data))
        count += 1
print(f"{count} screens written to {out}")
if count == 0:
    sys.exit("no screens rendered")' "$out"
[[ ${2:-} != m38 ]] || scripts/check-store-screens.sh "$out/store"
