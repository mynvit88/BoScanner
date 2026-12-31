# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

BoScanner is a Flutter document scanner for Android and iOS. All image processing runs on the device; nothing is uploaded.

## Commands

```sh
flutter pub get
flutter analyze
dart format lib test integration_test          # page width 90, set in analysis_options.yaml
flutter test
flutter test test/library_test.dart            # one file
flutter test --name 'book is split'            # one test, by name
SAMPLES_OUT=/some/dir flutter test test/processor_test.dart   # keep the rendered images to inspect them
flutter test integration_test/app_test.dart -d <device>       # real app on a device or simulator
flutter run
swift tool/make_icons.swift                    # regenerate all icons, run from the project root
```

CMake and Ninja are required (`brew install cmake ninja`): `dartcv4` compiles OpenCV from source in a build hook. The first build per platform takes minutes, later ones are cached. This also applies to `flutter test`, which runs real OpenCV on the host.

## Architecture

**Pages are non-destructive.** Each `ScanPage` keeps the untouched photo (`original`) and a `PageEdit` (crop quad, quarter turns, filter, kind). `image` and `thumb` are always re-rendered from those by `renderPage`: flatten, then straighten by `skew`, then rotate, then filter. New edits should become fields of `PageEdit`, never modifications of the rendered image.

**`Library` (`lib/data/library.dart`) is the only state holder.** It is a `ChangeNotifier` created in `main` and passed to screens through constructors; there is no state management package. All mutations go through its methods, which end in `_changed()` (notify listeners and save).

- Storage is a flat folder of JPEGs plus `index.json`, written via a temp file with the previous version kept as `index.bak.json`. An unreadable index is renamed to `*.damaged-*`, not overwritten.
- File names in the index are relative, because iOS moves the app container between updates. Resolve them with `library.pathOf`.
- Both halves of a book scan share one `original`. Delete files only through `_deleteUnused`, which checks for remaining references.
- Every render gets a new file name, so that Flutter's image cache does not show the old version.
- `addPage` and `editPage` run in a queue. `editPage` takes a function of the current `PageEdit`, so that quick repeated taps add up.
- On load, `_sweep` deletes every `.jpg` in the library folder that the index does not reference.
- Enums are saved by `name` (`PageFilter`, `PageKind`, `SortOrder`), so renaming a value makes existing indexes unreadable. The same goes for new fields without a default in `fromJson`.

**Imaging (`lib/imaging`)** uses OpenCV through `dartcv4`. The public async functions at the top of `processor.dart` wrap work in `Isolate.run`; the synchronous functions below them must not be called from the UI isolate. Pass paths, bytes and plain values between isolates, not `cv.Mat`.

- `Quad` holds corners normalised to 0..1, clockwise from the top left. Call `scale` before pixel-based methods such as `flatSize` and `paperSize`.
- `measureSkew` (`deskew.dart`) reads the slant from text lines and rules, not from the paper edge. `Library` measures it in `addPage`, in `findCrop` and after a manual crop (`editPage(straighten: true)`); ID cards are left out.
- Morphology calls need `borderType: cv.BORDER_REPLICATE`; the binding's default treats the outside as black and draws a false frame.
- `detectPage` serves live camera frames; stored photos use `findPage`, which fits the sides to the paper at a higher resolution and rejects printed frames such as tables. `recropPage` (button "Tự động cắt") also searches inside the current crop, and only there for book halves. Live frames are one plane: luminance on Android (in sensor orientation, so the quad is rotated afterwards) and BGRA on iOS.
- Only `imgproc` and `imgcodecs` are compiled in. Using another OpenCV module means adding it to `hooks.user_defines.dartcv4.include_modules` in `pubspec.yaml`.

**Scan flow (`lib/ui/scan_flow.dart`)** ties the screens together: camera or gallery → `preparePhoto`/`prepareBook` (import and detect) → `CropScreen` only for a manual single shot, or a single photo in which no page was found → `addPage` → `DocumentScreen`. One failed photo is counted and skipped rather than aborting the batch.

**Automatic capture** is decided by `AutoCapture` (`lib/imaging/auto_capture.dart`), plain Dart fed with one `FrameReading` per analysed camera frame. `CameraScreen` keeps `_shooting` true while `ReviewScreen` is open, so no frame can trigger another shot. After an accepted shot it waits for the page to leave the view. The on/off choice is stored in the library index.

**Export (`lib/export/exporter.dart`)** works on sheets, not pages: `sheetsOf` pairs neighbouring `PageKind.idCard` pages onto one real-size A4 sheet, whatever paper size is chosen.

**Sharing**: `shareDocuments` (`lib/ui/export_sheet.dart`) asks for a name when the document still has an automatic one (`lib/ui/name_sheet.dart`), exports with the default settings and opens the system sheet. On Android `MainActivity` adds Zalo as the first target of every chooser; iOS does not allow this.

**In-app update (Android only)**: `Updater` (`lib/update/updater.dart`) reads version.json from the link in `updateManifestUrl` (empty = off) and installs the APK through the `boscanner/app_update` channel in `MainActivity`. `UpdateGate` shows the dialog on the home screen only. This is the app's only network access. Release steps: `docs/app-update.md`; bump the build number in `pubspec.yaml` for every release.

## Conventions and pitfalls

- UI text is Vietnamese and written inline (no localisation layer); code and comments are English. Widget and integration tests find elements by this text, so changing a label can break them.
- Tests use synthetic photos from `test/samples.dart` instead of image fixtures; the integration test reuses them.
- `image` is pinned below 4.11.0 on purpose (see the comment in `pubspec.yaml`).
- The iOS deployment target is 15.0, also forced on all pods in `ios/Podfile`, because Xcode 27 rejects older targets.
- Android release builds are still signed with the debug key (`android/app/build.gradle.kts`).
- Icons are drawn by `tool/make_icons.swift`; edit the script, not the PNG files.
- `CamScanner-*.dmg` in the root is reference material, not part of the app.
- Do not run other `flutter` commands (`analyze`, `test`, `pub get`) while `flutter build apk` is running. They rewrite `GeneratedPluginRegistrant.java` with the dev-only `integration_test` plugin, and the release build then fails with "package dev.flutter.plugins.integration_test does not exist". Building again fixes it.
