{
  pkgs,
  config,
  lib,
  ...
}: let
  cfg = config.modules.gaming.prismlauncher;
in {
  options.modules.gaming.prismlauncher = {
    enable = lib.mkEnableOption "Enable prismlauncher";
  };
  config = lib.mkIf (config.modules.gaming.enable && cfg.enable) {
    programs.prismlauncher = {
      enable = true;
      package = pkgs.unstable.prismlauncher;
      settings = {
        ConsoleMaxLines = 100000;
        ShowConsole = true;
      };
    };
  };
}
