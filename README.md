# Glass7Zip

> [Version française](README.fr.md)

A native macOS 26 archive browser and editor built with SwiftUI, Liquid Glass, AppKit drag-and-drop file promises, and an embedded `7zz` binary — plus a sandboxed Quick Look extension powered by macOS's `libarchive`.

**[Download Glass7Zip.dmg (Latest Release)](https://github.com/matguitarist/Glass7Zip/releases/latest/download/Glass7Zip.dmg)**

## Features

- **Browse & Edit**: Open `.7z`, `.zip`, `.zipx`, `.rar`, `.tar`, `.gz`, `.tgz`, `.bz2`, and `.xz` archives. Add files (into the current subfolder), create folders/files, rename, and delete in place for `.7z`, `.zip`, and `.tar`.
- **Finder-Native Feel**: List and Icon Grid views with native macOS file-type icons, column sorting, breadcrumbs, path bar, Quick Look (`Space` or double-click), and drag-and-drop directly to and from Finder.
- **Create Archives**: Choose format (`.7z`, `.zip`, `.tar`), compression level (Store through Ultra), and optional password encryption (`-mhe=on` header encryption for `.7z`).
- **Fast & Safe**: Pure-Swift `.zip` single-file drag-out fast path via `ArchiveKit`, Zip Slip path traversal protection, archive integrity testing (`⇧⌘T`), and an Archive Inspector (`⌘I`).
- **Multi-Window & Search**: Open multiple archives side by side and search across the entire archive instantly.
- **Quick Look Extension**: Press Space on any supported archive right in Finder to inspect its contents.
- **English & French**: Follows macOS language with an in-app language picker in Settings, plus Sparkle auto-updates and an integrated Log window (`⌥⌘L`).

## Requirements

- macOS 26.0 or later (Apple Silicon)
- Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) to build from source

## Build & Test

```sh
./build.sh           # generate project, build, and install to ~/Applications/Glass7Zip.app
./build.sh --open    # build, install, and launch
```

Run unit tests:

```sh
xcodebuild -project Glass7Zip.xcodeproj -scheme Glass7Zip -configuration Debug \
  -derivedDataPath ~/Library/Developer/Glass7Zip/test-build CODE_SIGNING_ALLOWED=NO test
```

## Updating Bundled `7zz`

`Vendor/7zip/7zz` is an official macOS `7-Zip` console binary (LGPL / BSD — see `Vendor/7zip/License.txt`), committed so users don't need Homebrew. To update it with SHA-256 verification:

```sh
tools/update-7zz.sh <version> <sha256>
```

## License

MIT — see [LICENSE](LICENSE). Bundled `7zz` is licensed under [Vendor/7zip/License.txt](Vendor/7zip/License.txt).
