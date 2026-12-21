# SPDX-License-Identifier: MIT OR Apache-2.0
{
  description = "nixhomes — user homes as data: which home datasets a host carries, what is delivered into each, and the drives every consumer gets";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      forAllSystems = lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];
    in
    {
      # Pure library over a consumer's facts (`lib.homes.layout`, `lib.homes.layoutWithVms`),
      # app-data ensure script helper (`lib.appDataEnsure.mkAppDataEnsureScript`), and shared
      # NixOS and system-manager modules.
      lib = {
        homes = import ./lib/homes.nix { };
        appDataEnsure = import ./lib/app-data-ensure.nix;
        view = import ./lib/view.nix;
      };

      nixosModules = {
        default = ./modules/default.nix;
        homes = ./modules/homes.nix;
        appDataEnsure = ./modules/app-data-ensure.nix;
        shareView = ./modules/share-view.nix;
      };

      systemManagerModules = {
        default = ./modules/default.nix;
        homes = ./modules/homes.nix;
        appDataEnsure = ./modules/app-data-ensure.nix;
        shareView = ./modules/share-view.nix;
      };

      checks = forAllSystems (system: {
        homes-eval = import ./checks/homes-eval.nix { pkgs = nixpkgs.legacyPackages.${system}; };
        homes-module-eval = import ./checks/homes-module-eval.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          homesModule = self.nixosModules.default;
        };
        app-data-ensure = import ./checks/app-data-ensure.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          defaultModule = self.nixosModules.default;
        };
        share-view = import ./checks/share-view.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          defaultModule = self.nixosModules.default;
        };
      });

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}
