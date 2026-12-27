<!--
SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
SPDX-License-Identifier: MPL-2.0
-->

# Changelog

All notable changes to Plate by Plate. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions are
[calendar versions](https://calver.org/), `YY.MINOR.PATCH`: the year of the
release, then a count of that year's releases and a count of fixes to each, both
starting at 0 (26.0.0, then 26.0.1 for a fix, 26.1.0, and 27.0.0 in January).

## [Unreleased]

- Project setup, the app icon and PlateCore: nutrition, saved foods, log
  entries with day totals, and reading Mealie recipes.
- Every nutrient Apple Health keeps, plus trans fat and added sugar.
- `plated`, the server: MCP tools to log, list, fix and delete food, to save the
  foods you eat often and to log Mealie recipes, with a NixOS module and the API
  the app syncs with.
- The iPhone app: a day's food and totals, logging by hand, from a saved food or
  from a Mealie recipe, syncing with the server, and saving to Apple Health.
