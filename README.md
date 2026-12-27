<!--
SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
SPDX-License-Identifier: MPL-2.0
-->

# Plate by Plate

A food tracker for iPhone that an AI assistant can log to over MCP. Early days: the project and its core package are set up, and nothing can be logged yet.

## Plan

- **Server** (Rust, in this repo): MCP tools to log, list, fix and delete food, and to save the foods you eat often. You run it yourself.
- **iPhone app**: today's food with calorie, protein and sodium totals, logged by hand, from a saved food or from a [Mealie](https://mealie.io) recipe. It gets what the server logged and saves it all to Apple Health.

## How food is kept

- A **saved food** has a name, a brand, a serving size, its nutrition per serving and any nicknames.
- A **log entry** keeps its own copy of the name and nutrition, so correcting a saved food or a recipe later doesn't change past days.
- **Mealie recipes** stay in Mealie and are looked up when you log one.
- A nutrient nobody entered is missing, not zero.

## Building

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
just open      # xcodegen, then open PlateByPlate.xcodeproj
```

Set your team under Signing & Capabilities, or `DEVELOPMENT_TEAM` in
`project.yml`.

What doesn't need an iPhone lives in a Foundation-only package,
`Packages/PlateCore`, with its own tests that run with SwiftPM on Linux or a Mac
(`just test`).

## Layout

```
project.yml            XcodeGen spec (Info.plist generated)
Packages/PlateCore/    pure-Swift logic + XCTest
  Nutrition.swift      nutrients, amounts, reading them from text
  SavedFood.swift      foods you keep, and searching them
  LogEntry.swift       what you ate, and day totals
  Mealie.swift         recipes from a Mealie server
  ServerAddress.swift  cleans up a server address typed into Settings
  JSON.swift           how foods and entries are written as JSON
PlateByPlate/          the app
assets/app-icon.svg    icon source; re-export with
                       rsvg-convert -w 1024 -h 1024 assets/app-icon.svg -o AppIcon-1024.png
nix/                   flake-parts modules: dev shell, devfmt languages, reuse check
```

## Development

```sh
just           # list the recipes
just fmt       # swift-format and the other formatters (devfmt's treefmt setup)
just verify    # check formatting, then nix flake check (formatting, reuse lint)
just update    # relock the Nix pins (tack)
```

Nix inputs are pinned with [tack](https://github.com/manic-systems/tack) in
`.tack/pins.toml`, not flake inputs, so there is no `flake.lock`. The
`update-pins` workflow relocks them daily and commits the new lock to master.

Changes are recorded in [CHANGELOG.md](CHANGELOG.md). Versions are calendar
versions, `YY.MINOR.PATCH`.

## License

Plate by Plate is [REUSE](https://reuse.software) compliant; every file states
its license in an SPDX header or in `REUSE.toml` (`reuse lint` checks this, also
in `nix flake check`).

- The app, build files and docs are licensed under the
  [Mozilla Public License 2.0](LICENSES/MPL-2.0.txt).

- The app icon (`assets/app-icon*.svg` and the PNGs rendered from them in
  `PlateByPlate/Assets.xcassets/AppIcon.appiconset`) is licensed under
  [Creative Commons Attribution-ShareAlike 4.0](LICENSES/CC-BY-SA-4.0.txt).

- tack's vendored resolver (`.tack/default.nix`) is tack's, under the
  [European Union Public Licence 1.2](LICENSES/EUPL-1.2.txt).

### Name and logo

The Plate by Plate name and icon identify the Plate by Plate project. The
licenses above cover copyright, not trademarks: you're welcome to use the icon
to refer to Plate by Plate, but forks and derived apps must use their own name
and icon.
