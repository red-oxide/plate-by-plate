# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

# Exports the NixOS module with this flake's package as its default. The module
# itself lives in ../modules because devfmt loads every file in this directory
# as a flake-parts module.
{ self, lib, ... }:
let
  plated =
    { pkgs, ... }:
    {
      imports = [ ../modules/nixos.nix ];
      services.plated.package = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.plated;
    };
in
{
  flake.nixosModules = {
    inherit plated;
    default = plated;
  };
}
