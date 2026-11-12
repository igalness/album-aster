# Album Aster

Album Aster is a native macOS app that scans your photo libraries and charts how you shoot: cameras, lenses, focal lengths, years and places.

It reads three sources:

- a Lightroom (cloud) library (`.lrlibrary`)
- the Apple Photos library on your Mac
- any folder of image files

Album Aster is built with Swift, SwiftUI and Swift Charts. Everything runs on your Mac. The app is sandboxed, has no network access and only ever reads your libraries, never writes to them.

## Requirements

- macOS 15 or later
- Xcode 16 or later

## Project layout

| Path | What it is |
| --- | --- |
| `AsterCore/` | Swift package with the core logic (decoders, importers, store, statistics). No UI code. |
| `AlbumAster/` | The SwiftUI app, a thin layer over `AsterCore`. |

## Build

Open `AlbumAster/AlbumAster.xcodeproj` in Xcode and run the `AlbumAster` scheme, or build from the command line:

```sh
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster build
```

## Test

```sh
cd AsterCore
swift test
```

## Scan a Lightroom library from the command line

`aster-scan` prints statistics for a Lightroom (cloud) library as JSON: raw counts, and the clean brands, cameras, phone cameras, focal ranges and focal lengths the app charts. It only reads the library: the catalog is copied to a temporary folder and the copy is opened.

```sh
cd AsterCore
swift run -c release aster-scan ~/Pictures/"Lightroom Library.lrlibrary"
```

Add `--lens "<lens name>"` to also print the focal lengths of one lens.

## Review screenshots

`scripts/render-screens.sh [folder]` builds the Debug app and renders the sources grid, every statistic in both chart styles, the focal lengths of one lens, a linked hover and the appearance screen to PNG files (default `../pm/m2-screens`). They are drawn by the app's own views from the library the app has already scanned, so scan one in the app first.

## Data

Country lookup uses Natural Earth 1:50m Admin 0 country borders (public domain, naturalearthdata.com), packed by `scripts/make-countries.py` into `AsterCore/Sources/AsterCore/Resources/countries.json`.
