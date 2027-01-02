{
  lib,
  pkgs,
  config,
  ...
}: let
  cfg = config.modules.gaming.vicelauncher;
in {
  options.modules.gaming.vicelauncher = {
    enable = lib.mkEnableOption "Enable ViceLauncher";
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.vicelauncher;
      description = "ViceLauncher package.";
    };
  };

  config = lib.mkIf (config.modules.gaming.enable && cfg.enable) {
    home.packages = [cfg.package];
  };
}
