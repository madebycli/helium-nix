# NixOS module: `programs.helium`.
self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.helium;
  system = pkgs.stdenv.hostPlatform.system;
  wrapped =
    if cfg.commandLineArgs == [ ] then
      cfg.package
    else
      cfg.package.override { inherit (cfg) commandLineArgs; };
in
{
  options.programs.helium = {
    enable = lib.mkEnableOption "Helium Browser";

    package = lib.mkOption {
      type = lib.types.package;
      default =
        self.packages.${system}.helium or (throw "helium-nix: Helium is not packaged for ${system}");
      defaultText = lib.literalExpression "inputs.helium-nix.packages.\${pkgs.stdenv.hostPlatform.system}.helium";
      description = "The Helium package to install. Must support `.override { commandLineArgs = ...; }` when {option}`programs.helium.commandLineArgs` is set.";
    };

    commandLineArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "--enable-features=AcceleratedVideoDecodeLinuxGL"
        "--force-dark-mode"
      ];
      description = "Command-line flags that are always passed to Helium.";
    };

    policies = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
      example = lib.literalExpression ''
        {
          PasswordManagerEnabled = false;
          DefaultSearchProviderEnabled = true;
        }
      '';
      description = ''
        Enterprise policies, written to {file}`/etc/chromium/policies/managed/helium.json`.

        Helium keeps Chromium's policy directory, so these policies also apply to Chromium
        on the same system, and policies from {option}`programs.chromium` apply to Helium.
        Policy list: <https://chromeenterprise.google/policies/>
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ wrapped ];

    environment.etc."chromium/policies/managed/helium.json" = lib.mkIf (cfg.policies != { }) {
      text = builtins.toJSON cfg.policies;
    };
  };
}
