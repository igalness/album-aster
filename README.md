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
