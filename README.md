# Album Aster

Album Aster is a Mac app that reads your photo libraries and charts how you shoot: your brands, cameras, phone cameras, lenses, focal ranges, focal lengths, apertures, how far you stop down, years and countries, as pies, bars and rows of years. It also lists the gear you have used, lets you tick what you still own, and suggests a camera or lens to take out today.

The **Lenses** tab holds five views of the glass you shoot with: Lenses, Focal ranges, Focal lengths, Apertures and Stops down. **Apertures** counts your photos by f-number, in thirds of a stop. **Stops down** counts how far each photo was taken from the widest its lens opens, so a fast prime and a kit zoom can be compared; under it, one line counts the photos taken at ISO 3,200 or above while two or more stops down, light you could have let in. Pick one lens to see its own.

**Every lens has a page.** Click a lens in the list to see how much you used it and since when, how wide it opens, the camera it was mostly on, and small charts of its years, cameras, focal lengths and apertures. A prime shows its focal length, in full-frame terms too where the camera is known, instead of a chart of focal lengths; a phone's lens shows its years and cameras. Its counts and charts follow the date range you set, and Escape goes back to the list as you left it.

**Share Image** makes a picture of any chart to copy, share or drag out. On a lens's page it makes a lens card: the lens's name, its facts and its charts. A shared picture never holds a photo, or the name of a library or folder.

**Split by** divides each bar by a second thing: cameras by lens, years by camera. Cameras, Lenses and Years can be split by Stops down, to see which camera you shoot wide open.

![Album Aster showing the page of one lens in its sample library](docs/screenshot.png)

## Get it

- **Mac App Store:** <https://apps.apple.com/app/album-aster/id6833754261>
- **Direct download:** <https://albumaster.com>

Both are the same app. The download adds Check for Updates…, which opens the website.

## Privacy

**Nothing leaves this Mac.** That is the app's own line, on its first screen and in About. It is sandboxed, has no network entitlement, and only reads your libraries; it never writes to them. When it asks macOS for your Photos library it says: "Album Aster reads your Photos library on this Mac to chart how you shoot and to show a few of your photos on its tile. Nothing leaves your Mac."

## Sources

**Lightroom library**
- **What it reads:** a Lightroom (cloud) library, `Lightroom Library.lrlibrary`.
- **How you add it:** pick it on the Lightroom tile, drop it on the window, or open it with the app.
- **How it is read:**
  - The catalog (`Managed Catalog.mcat` with its `-wal` and `-shm` files) is copied into the app's container, and only the copy is opened.
  - The catalog's schema version is checked first. An unknown version imports nothing.
- **What you get:** everything: camera, lens, focal length, exposure, date, place and country, and each lens's maximum aperture where the catalog holds it.

**Apple Photos**
- **What it reads:** the system photo library, through PhotoKit, after the macOS permission prompt.
- **Pass one:** reads date, location, media kind and flags for the whole library, so Years and Countries are ready within seconds.
- **Pass two:** reads camera, lens, focal length and the lens's maximum aperture from the header of each original that is on this Mac. It can be paused, and resumes after a quit.
- **Originals only in iCloud:** these are never downloaded. To get their camera details, choose "Add camera details from iCloud photos…" on the tile and pick `Photos Library.photoslibrary`. Album Aster then reads a copy of the library's own database, read-only.
- **Countries:** looked up offline from coordinates.

**Folders**
- **What it reads:** any folder of image and video files, with its subfolders.
- **How you add it:** the Add folder tile, or drop the folder on the window.
- **How it is read:**
  - Only file headers are read, through ImageIO: JPEG, HEIC, TIFF, PNG and every RAW format macOS supports. That includes the lens's maximum aperture and its specification where the file has them.
  - A RAW file and a JPEG with the same name count as one photo.
  - Videos are recorded as videos.
  - A rescan reads only new or changed files.
  - No file is modified.

Once two sources are scanned, an **All sources** tile charts them together. A photo in two sources counts once in each.

**Each lens's widest aperture,** which Stops down measures from, comes from the files first, then from the lens's name ("XF35mmF1.4 R", "AF 75/1.2"), then from the widest aperture you ever recorded with it; the list says which. A zoom's widest changes along its range. A camera with a built-in lens stands in for its lens. A source last scanned by an earlier version has not read the files' values yet: Stops down says so, with a Rescan button, and the app never rescans on its own.

## Build it

You need macOS 15 or later and Xcode 27 (this release builds with Xcode 27.1).

| Path | What it is |
| --- | --- |
| `AsterCore/` | A Swift package with the core: the Lightroom, Apple Photos and folder readers, the file-header reader, the offline country lookup, the store (SQLite through GRDB), the clean-up rules and the statistics. No UI code. Also the `aster-scan` command-line tool. |
| `AlbumAster/` | The SwiftUI app, a thin layer over `AsterCore`. |
| `scripts/` | Checks, the app icon and the country-border resource. |

Open `AlbumAster/AlbumAster.xcodeproj` and run the **AlbumAster** scheme. It has two configurations for shipping:
- **Release**, the Mac App Store build;
- **Direct**, the direct download (scheme **AlbumAster Direct**), which differs only by Check for Updates….

From the command line:

```sh
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster -configuration Release build
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme "AlbumAster Direct" -configuration Direct build
```

Signing uses the author's team. To build signed, set your own team in the project's Signing & Capabilities, and your own bundle identifier.

`scripts/make-dmg.sh` and `scripts/render-screens.sh` are the author's release scripts: they write into a planning folder beside the repository, which is not published.

### Test

```sh
cd AsterCore
swift test
```

The UI tests (the `AlbumAsterUITests` target) run the Debug app with `-isolated`: a throwaway store and settings, so they never touch your own. The core's tests use a small synthetic Lightroom library in `AsterCore/Tests/AsterCoreTests/Fixtures` and image files they make themselves. No real photos or catalogs are in the repository.

### Scan a Lightroom library from the command line

`aster-scan` prints statistics for a Lightroom library as JSON. It only reads the library.

```sh
cd AsterCore
swift run -c release aster-scan ~/Pictures/"Lightroom Library.lrlibrary"
```

Add `--lens "<lens name>"` to also print the focal lengths of one lens.

## License

The code is under the MIT license: see [`LICENSE`](LICENSE).

The name "Album Aster" and the app icon are not covered by that license.

Album Aster includes:
- **GRDB** (MIT), by Gwendal Roué: [`AlbumAster/AlbumAster/Acknowledgements/GRDB-LICENSE.txt`](AlbumAster/AlbumAster/Acknowledgements/GRDB-LICENSE.txt).
- **Anton** and **Playfair Display** (SIL Open Font License 1.1): [`Anton-OFL.txt`](AlbumAster/AlbumAster/Fonts/Anton-OFL.txt) and [`PlayfairDisplay-OFL.txt`](AlbumAster/AlbumAster/Fonts/PlayfairDisplay-OFL.txt) in `AlbumAster/AlbumAster/Fonts/`.
- **Country borders** from Natural Earth (public domain), packed by `scripts/make-countries.py` into `AsterCore/Sources/AsterCore/Resources/countries.json`.

Issues are welcome.
