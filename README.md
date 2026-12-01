# Album Aster

Album Aster is a native macOS app that scans your photo libraries and charts how you shoot. It shows eight statistics as pie and bar charts: brands, cameras, phone cameras, lenses, focal ranges, focal lengths, years and countries.

Everything runs on your Mac. The app is sandboxed, has no network access, and only ever reads your libraries. It never writes to them.

## Sources

**Lightroom library**
- **What it reads:** a Lightroom (cloud) library, `Lightroom Library.lrlibrary`.
- **How you add it:** pick it on the Lightroom tile, drop it on the window, or open it with the app.
- **How it is read:**
  - The catalog (`Managed Catalog.mcat` with its `-wal` and `-shm` files) is copied into the app's container, and only the copy is opened.
  - The catalog's schema version is checked first. An unknown version imports nothing.
- **What you get:** everything: camera, lens, focal length, exposure, date, place and country.

**Apple Photos**
- **What it reads:** the system photo library, through PhotoKit, after the macOS permission prompt.
- **Pass one:** reads date, location, media kind and flags for the whole library, so Years and Countries are ready within seconds.
- **Pass two:** reads camera, lens and focal length from the header of each original that is on this Mac. It can be paused, and resumes after a quit.
- **Originals only in iCloud:** these are never downloaded. To get their camera details, choose "Add camera details from iCloud photos…" on the tile and pick `Photos Library.photoslibrary`. Album Aster then reads a copy of the library's own database, read-only.
- **Countries:** looked up offline from coordinates.

**Folders**
- **What it reads:** any folder of image and video files, with its subfolders.
- **How you add it:** the Add folder tile, or drop the folder on the window.
- **How it is read:**
  - Only file headers are read, through ImageIO: JPEG, HEIC, TIFF, PNG and every RAW format macOS supports.
  - A RAW file and a JPEG with the same name count as one photo.
  - Videos are recorded as videos.
  - A rescan reads only new or changed files.
  - No file is modified.

Once two sources are scanned, an **All sources** tile charts them together. A photo in two sources counts once in each.

## Requirements

- macOS 15 or later
- Xcode 16 or later (built and tested with Xcode 27)

## Project layout

| Path | What it is |
| --- | --- |
| `AsterCore/` | Swift package with the core logic: MessagePack decoder, Lightroom, folder and Apple Photos importers, file-header reader, country lookup, store (SQLite through GRDB), clean-up rules and statistics. No UI code. Also the `aster-scan` command-line tool. |
| `AlbumAster/` | The SwiftUI app, a thin layer over `AsterCore`: sources grid, statistics view with Swift Charts, settings. |
| `scripts/` | Screenshot rendering, the app icon and the country-border resource. |

## Build

Open `AlbumAster/AlbumAster.xcodeproj` in Xcode and run the `AlbumAster` scheme, or from the command line:

```sh
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster build
```

A Release archive, sandboxed with the hardened runtime:

```sh
xcodebuild archive -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster \
  -configuration Release -archivePath build/AlbumAster.xcarchive
```

The Debug menu and the debug launch options exist in Debug builds only:
- `-renderScreens`
- `-rescanLightroom`
- `-scanApplePhotos`
- `-measurePhotos`
- `-simulate <case>`

## Test

```sh
cd AsterCore
swift test
```

Only one Album Aster runs at a time, whichever copy (App Store or direct download) is started. `scripts/test-single-instance.sh` starts the built app twice and checks that one process is left, the first one, frontmost; quit any running copy first.

The tests use a small synthetic Lightroom library in `AsterCore/Tests/AsterCoreTests/Fixtures` and image files they generate themselves. No real photos or catalogs are in the repository.

## Render screenshots

```sh
scripts/render-screens.sh [folder]
```

This builds the Debug app and renders, from the store the app has already scanned, so scan your sources in the app first:
- the sources grid
- every statistic for every source and for All sources
- the error messages and empty states
- the settings screen

The PNG files are drawn by the app's own views at 1280 × 820 points.

## Scan a Lightroom library from the command line

`aster-scan` prints statistics for a Lightroom library as JSON: raw counts, and the clean brands, cameras, phone cameras, focal ranges and focal lengths the app charts. It only reads the library.

```sh
cd AsterCore
swift run -c release aster-scan ~/Pictures/"Lightroom Library.lrlibrary"
```

Add `--lens "<lens name>"` to also print the focal lengths of one lens.

## Data and fonts

- **Country lookup:** uses Natural Earth 1:50m Admin 0 country borders (public domain, naturalearthdata.com), packed by `scripts/make-countries.py` into `AsterCore/Sources/AsterCore/Resources/countries.json`.
- **Fonts:** Anton and Playfair Display Italic are bundled under the SIL Open Font Licence; the licence texts are in `AlbumAster/AlbumAster/Fonts/`.
- **App icon:** drawn by `scripts/make-app-icon.swift`: the layered `AppIcon.icon` (ground, petals and centre, which macOS 26 and later draw as glass), the flat PNG set in `AppIcon.appiconset`, and the three layers as SVG files for the design folder. `scripts/read-app-icon.swift` reads a built app's icon back at every size.
