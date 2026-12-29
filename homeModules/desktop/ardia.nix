{
  lib,
  pkgs,
  config,
  inputs,
  ...
}: let
  cfg = config.modules.desktop.ardia;
in {
  options.modules.desktop.ardia = {
    enable = lib.mkEnableOption "Enable ardia";
  };
  config = lib.mkIf cfg.enable {
    home.packages = [
      inputs.ardia.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];
  };
}
