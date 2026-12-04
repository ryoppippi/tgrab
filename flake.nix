{
  description = "tgrab";

  nixConfig = {
    extra-substituters = [ "https://ryoppippi.cachix.org" ];
    extra-trusted-public-keys = [
      "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms="
    ];
  };

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    crane.url = "github:ipetkov/crane";
    # NOTE(2026-12-04): Keep repo-hooks on its own nixpkgs. Its hk then matches the build on ryoppippi.cachix.org instead of compiling locally.
    repo-hooks.url = "github:x-ryoppippi/repo-hooks.nix";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.treefmt-nix.flakeModule
        inputs.repo-hooks.flakeModules.default
      ];

      systems = import ./systems.nix;

      perSystem =
        {
          config,
          lib,
          pkgs,
          system,
          ...
        }:
        let
          toolchain = pkgs.rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
          craneLib = (inputs.crane.mkLib pkgs).overrideToolchain toolchain;
        in
        {
          _module.args.pkgs = import inputs.nixpkgs {
            inherit system;
            overlays = [ (import inputs.rust-overlay) ];
          };

          treefmt = {
            projectRootFile = "flake.nix";
            settings.global.excludes = [
              ".github/tagpr-template.md"
            ];
            programs = {
              rustfmt = {
                enable = true;
                # Use rustfmt from the pinned toolchain
                package = toolchain;
              };
              oxfmt.enable = true;
              taplo.enable = true;
              deadnix.enable = true;
              statix.enable = true;
              typos.enable = true;
            };
          };

          packages = {
            tgrab = pkgs.callPackage ./package.nix { inherit craneLib; };
            default = config.packages.tgrab;
          };

          repo-hooks.settings.hooks.pre-commit = {
            fix = true;
            stash = "git";
            steps = {
              treefmt = {
                glob = "**/*";
                check = "${lib.getExe config.treefmt.build.wrapper} --fail-on-change --no-cache {{files}}";
                fix = "${lib.getExe config.treefmt.build.wrapper} {{files}}";
              };
              gitleaks = {
                depends = [ "treefmt" ];
                check = "${lib.getExe pkgs.gitleaks} protect --staged --config .gitleaks.toml";
              };
            };
          };

          checks = {
            build = config.packages.default;
            tests = craneLib.cargoTest (
              config.packages.default.passthru.commonArgs
              // {
                inherit (config.packages.default.passthru) cargoArtifacts;
              }
            );
          };

          apps.dev = {
            type = "app";
            # Runs `cargo run` with the pinned toolchain and required flags.
            # Usage: nix run .#dev -- <url>
            program = toString (
              pkgs.writeShellScript "tgrab-dev" ''
                export RUSTFLAGS="--cfg reqwest_unstable"
                exec ${toolchain}/bin/cargo run -- "$@"
              ''
            );
          };

          devShells.default = pkgs.mkShell {
            inherit (config.repo-hooks) shellHook;
            nativeBuildInputs = [
              toolchain
              config.treefmt.build.wrapper
              config.repo-hooks.runner
            ];
          };
        };
    };
}
