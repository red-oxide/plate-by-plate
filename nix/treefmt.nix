# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

# Languages devfmt formats beyond its defaults (Nix, shell, just, TOML,
# Markdown, JSON, YAML).
_: {
  perSystem.treefmt.devfmt = {
    rust.enable = true;
    swift.enable = true;
    xml.enable = true;
  };
}
