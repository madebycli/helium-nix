# Home Manager module: `programs.helium`.
#
# Chromium-based browsers read enterprise policies only from /etc on Linux, so
# policies are set through the NixOS module, not here.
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
      example = [ "--force-dark-mode" ];
      description = "Command-line flags that are always passed to Helium.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      (
        if cfg.commandLineArgs == [ ] then
          cfg.package
        else
          cfg.package.override { inherit (cfg) commandLineArgs; }
      )
    ];
  };
}
