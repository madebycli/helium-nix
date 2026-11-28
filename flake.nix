{
  description = "Native Nix package for the official Helium Browser Linux release";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = lib.genAttrs systems;

      # `makeOverridable` gives the package `.override { commandLineArgs = ...; }`.
      heliumFor =
        pkgs:
        lib.makeOverridable (import ./package.nix) {
          inherit pkgs;
          system = pkgs.stdenv.hostPlatform.system;
        };
      packageFor = system: heliumFor nixpkgs.legacyPackages.${system};
    in
    {
      packages = forAllSystems (
        system:
        let
          helium = packageFor system;
        in
        {
          inherit helium;
          default = helium;
        }
      );

      apps = forAllSystems (system: {
        helium = {
          type = "app";
          program = "${self.packages.${system}.helium}/bin/helium";
          meta.description = "Run the Helium Browser";
        };
        default = self.apps.${system}.helium;
      });

      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          helium = self.packages.${system}.helium;
        in
        {
          inherit helium;

          release-metadata = pkgs.runCommand "helium-release-metadata" { } ''
            set -euo pipefail
            version="${helium.version}"
            test -n "$version"
            test -x ${helium}/bin/helium
            ${helium}/bin/helium --version > "$out"
            grep -F "$version" "$out"
          '';

          # Helium must reach PulseAudio/PipeWire with its own name and icon.
          audio-stream = import ./tests/audio-stream.nix { inherit pkgs helium; };

          # The override and both modules evaluate and produce what they promise.
          modules = import ./tests/modules.nix {
            inherit pkgs self;
            nixosSystem = lib.nixosSystem;
          };

          formatting = pkgs.runCommand "helium-nix-formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
            cd ${self}
            nixfmt --check $(find . -name '*.nix' -not -path './.git/*')
            touch "$out"
          '';
        }
      );

      legacyPackages = forAllSystems (system: {
        helium = self.packages.${system}.helium;
      });

      overlays.default =
        final: _prev:
        lib.optionalAttrs (builtins.elem final.stdenv.hostPlatform.system systems) {
          helium = heliumFor final;
        };

      nixosModules = {
        helium = import ./modules/nixos.nix self;
        default = self.nixosModules.helium;
      };

      homeModules = {
        helium = import ./modules/home-manager.nix self;
        default = self.homeModules.helium;
      };
      # Older Home Manager setups look for this name.
      homeManagerModules = self.homeModules;

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              git
              gnupg
              nixfmt
              python3
            ];
          };
        }
      );
    };
}
