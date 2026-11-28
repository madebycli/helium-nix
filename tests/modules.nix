# Evaluation-only checks for `helium.override` and the NixOS and Home Manager modules.
# Nothing here builds a second copy of Helium: the assertions read derivation attributes.
{
  pkgs,
  self,
  nixosSystem,
}:

let
  inherit (pkgs) lib;
  system = pkgs.stdenv.hostPlatform.system;
  helium = self.packages.${system}.helium;
  flags = [
    "--force-dark-mode"
    "--flag with space"
  ];
  policies = {
    PasswordManagerEnabled = false;
  };

  passesFlags =
    package: lib.all (flag: lib.hasInfix (lib.escapeShellArg flag) package.drvAttrs.installPhase) flags;
  isHelium = package: (package.pname or "") == "helium";

  overridden = helium.override { commandLineArgs = flags; };

  nixos = nixosSystem {
    modules = [
      self.nixosModules.default
      {
        nixpkgs.hostPlatform = system;
        boot.isContainer = true;
        system.stateVersion = "26.05";
        programs.helium = {
          enable = true;
          commandLineArgs = flags;
          inherit policies;
        };
      }
    ];
  };
  nixosHelium = lib.filter isHelium nixos.config.environment.systemPackages;

  # Minimal stand-in for Home Manager's `home.packages`.
  home = lib.evalModules {
    modules = [
      self.homeModules.default
      {
        options.home.packages = lib.mkOption {
          type = lib.types.listOf lib.types.package;
          default = [ ];
        };
        config = {
          _module.args.pkgs = pkgs;
          programs.helium = {
            enable = true;
            commandLineArgs = flags;
          };
        };
      }
    ];
  };
  homeHelium = lib.filter isHelium home.config.home.packages;

  checks = [
    (lib.assertMsg (passesFlags overridden) "helium.override does not pass commandLineArgs")
    (lib.assertMsg (!passesFlags helium) "the default package must not carry the test flags")
    (lib.assertMsg (
      lib.length nixosHelium == 1 && passesFlags (lib.head nixosHelium)
    ) "the NixOS module does not install Helium with its commandLineArgs")
    (lib.assertMsg (
      builtins.fromJSON nixos.config.environment.etc."chromium/policies/managed/helium.json".text
      == policies
    ) "the NixOS module does not write the policies")
    (lib.assertMsg (
      lib.length homeHelium == 1 && passesFlags (lib.head homeHelium)
    ) "the Home Manager module does not install Helium with its commandLineArgs")
  ];
in
assert lib.all lib.id checks;
pkgs.runCommand "helium-nix-modules" { } "touch $out"
