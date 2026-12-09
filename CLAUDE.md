# Glass7Zip

Native macOS 26 archive manager (7z, zip, rar, tar, gz, bz2, xz) with a sandboxed Quick Look extension.

## Layout

- `project.yml`: XcodeGen spec (app target `Glass7Zip`, Quick Look extension `Glass7ZipQuickLook`, test target `Glass7ZipTests`).
- `Glass7Zip/`: SwiftUI + AppKit app sources, `Localizable.xcstrings` (en + fr).
- `QuickLookExtension/`: sandboxed `QLPreviewingController` using system `libarchive` (`archive_shim.h`).
- `Icon/AppIcon.icon/`: Liquid Glass Icon Composer icon compiled by Xcode.
- `Vendor/7zip/`: bundled official `7zz` macOS binary + `License.txt` (updated via `tools/update-7zz.sh`).
- `Tests/`: Swift Testing unit tests.

## Kits

- `ProcessKit`: `Shell.run`, `Shell.runSync`, `Shell.locate("7zz")`.
- `ArchiveKit`: Zip Slip validation (`Zip.unsafeEntry`) and pure-Swift single-file `.zip` drag-out fast path (`Zip.extractSync`).
- `LogKitUI`: `LogStore.app` + Log window (`⌥⌘L`).
- `AppShellUpdates`: `LanguagePicker`, Sparkle `AppUpdater` (`UpdatesSection`, `CheckForUpdatesButton`), `.noInitialFocus()`, `.fitsContent()`.

## Build and Test

- Build & install to `~/Applications/Glass7Zip.app`: `./build.sh` (add `--open` to launch).
- Unit tests: `xcodebuild -project Glass7Zip.xcodeproj -scheme Glass7Zip -configuration Debug -derivedDataPath ~/Library/Developer/Glass7Zip/test-build CODE_SIGNING_ALLOWED=NO test`.
- Regenerate project after editing `project.yml`: `xcodegen generate`.
