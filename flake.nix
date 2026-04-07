{
  description = "Nix flake for the nono workspace";

  inputs = {
    crane.url = "github:ipetkov/crane";
    flake-parts.url = "github:hercules-ci/flake-parts";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    systems.url = "github:nix-systems/default";
  };

  outputs =
    inputs@{
      crane,
      flake-parts,
      nixpkgs,
      rust-overlay,
      systems,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = import systems;

      perSystem =
        { system, ... }:
        let
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ rust-overlay.overlays.default ];
          };
          lib = pkgs.lib;

          nonoCliManifest = builtins.fromTOML (builtins.readFile ./crates/nono-cli/Cargo.toml);
          version = nonoCliManifest.package.version;

          rustToolchain = pkgs.rust-bin.stable.latest.default.override {
            extensions = [
              "clippy"
              "rust-src"
              "rustfmt"
            ];
          };

          craneLib = (crane.mkLib pkgs).overrideToolchain rustToolchain;

          hasPathPrefix =
            prefix: path:
            let
              prefixString = toString prefix;
              pathString = toString path;
            in
            pathString == prefixString || lib.hasPrefix "${prefixString}/" pathString;

          src = lib.cleanSourceWith {
            src = ./.;
            filter =
              path: type:
              craneLib.filterCargoSources path type
              || hasPathPrefix ./crates/nono/schema path
              || hasPathPrefix ./crates/nono-cli/data path;
          };

          commonArgs = {
            inherit src;
            pname = "nono";
            inherit version;
            strictDeps = true;
            doCheck = false;
            nativeBuildInputs = [ pkgs.pkg-config ];
            buildInputs =
              lib.optionals pkgs.stdenv.isLinux [ pkgs.dbus ]
              ++ lib.optionals pkgs.stdenv.isDarwin (
                with pkgs.darwin.apple_sdk.frameworks;
                [
                  AppKit
                  CoreFoundation
                  Foundation
                  Security
                  SystemConfiguration
                ]
              );
          };

          cargoArtifacts = craneLib.buildDepsOnly (commonArgs // { pname = "nono-deps"; });

          nono = craneLib.buildPackage (
            commonArgs
            // {
              inherit cargoArtifacts;
              cargoExtraArgs = "-p nono-cli";
              meta.mainProgram = "nono";
            }
          );

          nonoFfi = craneLib.buildPackage (
            commonArgs
            // {
              pname = "nono-ffi";
              inherit cargoArtifacts;
              cargoExtraArgs = "-p nono-ffi";
            }
          );
        in
        {
          _module.args.pkgs = pkgs;

          packages = {
            default = nono;
            nono = nono;
            nono-ffi = nonoFfi;
          };

          apps.default = {
            type = "app";
            program = "${nono}/bin/nono";
          };

          checks = {
            build = nono;
            ffi = nonoFfi;
            clippy = craneLib.cargoClippy (
              commonArgs
              // {
                inherit cargoArtifacts;
                cargoClippyExtraArgs = "--workspace --all-targets --all-features -- -D warnings -D clippy::unwrap_used";
              }
            );
            fmt = craneLib.cargoFmt {
              inherit src version;
              pname = "nono-fmt";
            };
            test = craneLib.cargoTest (
              commonArgs
              // {
                inherit cargoArtifacts;
                cargoExtraArgs = "--workspace";
              }
            );
          };

          devShells.default = pkgs.mkShell {
            inputsFrom = [
              nono
              nonoFfi
            ];
            packages = with pkgs; [
              cargo-audit
              cargo-watch
              nixfmt
              rust-cbindgen
              rust-analyzer
              rustToolchain
            ];
            shellHook = ''
              export CARGO_TERM_COLOR=always
            '';
          };

          formatter = pkgs.nixfmt;
        };
    };
}
