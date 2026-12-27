# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

# plated, the server, built with crane.
_: {
  perSystem =
    {
      pkgs,
      lib,
      craneLib,
      ...
    }:
    let
      commonArgs = {
        pname = "plated";
        inherit ((lib.importTOML ../Cargo.toml).workspace.package) version;
        src = lib.fileset.toSource {
          root = ../.;
          fileset = lib.fileset.unions [
            ../Cargo.toml
            ../Cargo.lock
            # Tests compare them with the app.
            ../fixtures
            (craneLib.fileset.commonCargoSources ../crates)
          ];
        };
        strictDeps = true;
        # The Mealie test needs the system's certificates to start.
        nativeCheckInputs = [ pkgs.cacert ];
      };
      cargoArtifacts = craneLib.buildDepsOnly commonArgs;
    in
    {
      packages = rec {
        plated = craneLib.buildPackage (
          commonArgs
          // {
            inherit cargoArtifacts;
            meta = {
              description = "Food log AI assistants can write to over MCP, for Plate by Plate";
              homepage = "https://github.com/red-oxide/plate-by-plate";
              license = lib.licenses.mpl20;
              mainProgram = "plated";
              platforms = lib.platforms.unix;
            };
          }
        );
        default = plated;
      };

      checks.clippy = craneLib.cargoClippy (
        commonArgs
        // {
          inherit cargoArtifacts;
          cargoClippyExtraArgs = "--workspace --all-targets -- -D warnings";
        }
      );
    };
}
