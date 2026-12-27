# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

_: {
  perSystem =
    {
      pkgs,
      lib,
      config,
      craneLib,
      ...
    }:
    {
      # The Rust toolchain the server builds with. XcodeGen generates the Xcode
      # project; Xcode itself comes from Apple. On Linux, Swift runs the tests
      # of Packages/PlateCore (`just test`); on a Mac, Xcode's Swift does.
      devShells.default = craneLib.devShell {
        packages = [
          config.treefmt.build.wrapper
          pkgs.cargo-deny
          pkgs.just
          pkgs.reuse
        ]
        ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ pkgs.xcodegen ]
        ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
          pkgs.swift
          pkgs.swiftpm
          pkgs.llvm
        ];
      };

      formatter = config.treefmt.build.wrapper;
    };
}
