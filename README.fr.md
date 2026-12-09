# Glass7Zip

> [English version](README.md)

Un gestionnaire et éditeur d’archives natif pour macOS 26, conçu avec SwiftUI, Liquid Glass, le glisser-déposer AppKit (`NSFilePromiseProvider`) et un binaire `7zz` intégré — accompagné d’une extension Coup d’œil dans le bac à sable reposant sur `libarchive`.

**[Télécharger Glass7Zip.dmg (dernière version)](https://github.com/matguitarist/Glass7Zip/releases/latest/download/Glass7Zip.dmg)**

## Fonctionnalités

- **Explorer et modifier** : ouvrez les archives `.7z`, `.zip`, `.zipx`, `.rar`, `.tar`, `.gz`, `.tgz`, `.bz2` et `.xz`. Ajoutez des fichiers (dans le sous-dossier courant), créez des dossiers ou fichiers, renommez et supprimez directement dans les archives `.7z`, `.zip` et `.tar`.
- **Expérience native Finder** : présentation par liste et par icônes avec les icônes système macOS, tri par colonne, fil d’Ariane, barre de chemin, Coup d’œil (`Espace` ou double-clic) et glisser-déposer bidirectionnel avec le Finder.
- **Création d’archives** : choix du format (`.7z`, `.zip`, `.tar`), du niveau de compression (de Stocker à Ultra) et du chiffrement par mot de passe (avec chiffrement des noms de fichiers `-mhe=on` pour `.7z`).
- **Rapide et sûr** : extraction rapide en Swift pur pour les fichiers `.zip` non chiffrés via `ArchiveKit`, protection contre le Zip Slip, vérification d’intégrité (`⇧⌘T`) et inspecteur d’archive (`⌘I`).
- **Multi-fenêtres et recherche** : ouvrez plusieurs archives côte à côte et recherchez instantanément dans toute l’archive.
- **Extension Coup d’œil** : appuyez sur Espace sur n’importe quelle archive dans le Finder pour voir son contenu.
- **Français et anglais** : suit la langue de macOS avec sélecteur dans Réglages, mises à jour automatiques Sparkle et fenêtre Journal intégrée (`⌥⌘L`).

## Prérequis

- macOS 26.0 ou ultérieur (Apple Silicon)
- Xcode 26+ et [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) pour compiler depuis les sources

## Compilation et tests

```sh
./build.sh           # génère le projet, compile et installe dans ~/Applications/Glass7Zip.app
./build.sh --open    # compile, installe et lance l’application
```

## Licence

MIT — voir [LICENSE](LICENSE). Le binaire `7zz` intégré est distribué selon [Vendor/7zip/License.txt](Vendor/7zip/License.txt).
