<!--
SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
SPDX-License-Identifier: MPL-2.0
-->

# Plate by Plate

A food tracker for iPhone that an AI assistant can log to over MCP. It's new: the server and the app both work, and neither has a release yet.

## What it is

- **Server** (`plated`): MCP tools to log, list, fix and delete food, and to save the foods you eat often. You run it yourself.
- **iPhone app**: today's food with calorie, protein and sodium totals, logged by hand, from a saved food or from a [Mealie](https://mealie.io) recipe. It syncs with the server and saves everything to Apple Health. Without a server, everything stays on the phone.

## How food is kept

- A **saved food** has a name, a brand, a serving size, its nutrition per serving and any nicknames.
- A **log entry** keeps its own copy of the name and nutrition, so correcting a saved food or a recipe later doesn't change past days.
- **Mealie recipes** stay in Mealie and are looked up when you log one.
- A nutrient nobody entered is missing, not zero. Totals say how many entries don't list one.
- **Nutrients** are everything Apple Health keeps (energy, protein, carbohydrates, fats, vitamins, minerals, caffeine and water), plus trans fat and added sugar.

## Server

`plated` keeps the log in SQLite. Assistants use it at `/mcp` (Streamable HTTP), and the app syncs over `/api/v1`. Both send a token, `Authorization: Bearer …`; without it only `/health` answers. It speaks plain HTTP, so put it behind a reverse proxy with TLS.

On NixOS, with this flake's `nixosModules.default`:

```nix
services.plated = {
  enable = true;
  tokenFile = "/run/secrets/plated-token"; # openssl rand -hex 32
  # Optional, to log its recipes.
  mealie = {
    url = "http://127.0.0.1:9000";
    tokenFile = "/run/secrets/plated-mealie-token";
  };
};
```

Then point an assistant at it. For Claude Code:

```sh
claude mcp add --transport http plate https://plate.example.com/mcp --header "Authorization: Bearer $TOKEN"
```

Elsewhere, `plated --help` lists the options.

| Tool | What it does |
| --- | --- |
| `log_food` | logs a saved food, a Mealie recipe, or anything by name and nutrition |
| `list_log` | a day's food and totals, or several days' |
| `update_log_entry`, `delete_log_entry` | fix or remove an entry |
| `save_food`, `search_foods` | keep a food, and find it again |
| `update_food`, `delete_food` | fix or remove a saved food |
| `search_recipes` | finds Mealie recipes |

The app's side:

| Request | What it does |
| --- | --- |
| `GET /api/v1/changes?since=N` | what changed after `N`, up to 500 at a time; ask again with `next`, right away if `more` |
| `PUT /api/v1/foods/{id}` or `/entries/{id}` | stores a copy with a higher `version`; 409 with the server's copy if that's as new, 410 if it was deleted |
| `DELETE /api/v1/foods/{id}` or `/entries/{id}` | deletes it; fine to repeat |

## Building

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
just open      # xcodegen, then open PlateByPlate.xcodeproj
```

To look around without logging anything, run it with the arguments
`--sample-data` and, for another tab, `--screen foods` (debug builds only).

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
  Library.swift        everything the phone keeps
  Sync.swift           syncing it with the server
  Drafts.swift         amounts while they're being typed
PlateByPlate/          the app: AppModel, Services (Health, web, keychain), Views
crates/plated/         the server
modules/nixos.nix      its NixOS module (services.plated)
fixtures/              what the app and the server have to agree on; both test it
assets/app-icon.svg    icon source; re-export with
                       rsvg-convert -w 1024 -h 1024 assets/app-icon.svg -o AppIcon-1024.png
nix/                   flake-parts modules: packages, checks, dev shell, devfmt languages
```

## Development

```sh
just           # list the recipes
just test-server
just fmt       # swift-format and the other formatters (devfmt's treefmt setup)
just verify    # check formatting, then nix flake check (the server, its module in a VM, reuse lint)
just update    # relock the Nix pins (tack)
```

Nix inputs are pinned with [tack](https://github.com/manic-systems/tack) in
`.tack/pins.toml`, not flake inputs, so there is no `flake.lock`. The
`update-pins` workflow relocks them daily and commits the new lock to master.

Changes are recorded in [CHANGELOG.md](CHANGELOG.md). Versions are calendar
versions, `YY.MINOR.PATCH`. Pushing a tag, `vYY.MINOR.PATCH`, builds the app and
uploads it to TestFlight (`.github/workflows/testflight.yml`, which lists the
secrets it needs).

## License

Plate by Plate is [REUSE](https://reuse.software) compliant; every file states
its license in an SPDX header or in `REUSE.toml` (`reuse lint` checks this, also
in `nix flake check`).

- The app, server, build files and docs are licensed under the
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
