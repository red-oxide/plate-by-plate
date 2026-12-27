# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0

set dotenv-load := false

# Every input is a tack pin (.tack/pins.toml); nixpkgs only packages tack 1.0.x
tack := "nix run github:manic-systems/tack/v2.0.0 --"

# List available recipes
default:
    @just --list

# Generate PlateByPlate.xcodeproj from project.yml (macOS)
project:
    xcodegen

# Generate the project and open it in Xcode (macOS)
open: project
    open PlateByPlate.xcodeproj

# Build for the iOS simulator without signing, as CI does (macOS)
build: project
    xcodebuild build -project PlateByPlate.xcodeproj -scheme PlateByPlate -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO

# Build the server
build-server:
    cargo build --workspace

# Run the server's tests
test-server:
    cargo test --workspace

# Lint the server with Clippy, warnings as errors (as CI does)
lint-server:
    cargo clippy --workspace --all-targets -- -D warnings

# Check the server's dependencies: advisories, licenses, duplicates and sources
deny:
    cargo deny check

# Run the unit tests of PlateCore with SwiftPM: no Xcode or simulator (Linux or macOS)
test:
    swift test --package-path Packages/PlateCore

# Run the unit tests in an iPhone simulator (macOS)
test-app: project
    xcodebuild test -project PlateByPlate.xcodeproj -scheme PlateByPlate -destination "id=$(xcrun simctl list devices available --json | jq -r '[.devices[][] | select(.name | startswith("iPhone"))][0].udid')" -configuration Debug CODE_SIGNING_ALLOWED=NO

# Run the flake checks: the server, its module in a VM, formatting and licensing
check:
    nix flake check

# Format Swift, Rust, Nix and the other configured files
fmt:
    nix fmt

# Check formatting without modifying files (the flake's treefmt check, run on a copy)
fmt-check:
    nix build --no-link ".#checks.$(nix eval --impure --raw --expr builtins.currentSystem).treefmt"

# Update every tack pin (.tack/pins.toml)
update:
    {{ tack }} update

# Update specific pins, e.g. `just update-input nixpkgs`
update-input +inputs:
    {{ tack }} update {{ inputs }}

# Check formatting and the flake
verify: fmt-check check
