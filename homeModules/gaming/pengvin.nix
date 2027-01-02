{
  lib,
  pkgs,
  config,
  inputs,
  ...
}: let
  cfg = config.modules.gaming.pengvin;
  icons = "${inputs.pengvin}/crates/pengvin-gui/assets";
in {
  options.modules.gaming.pengvin = {
    enable = lib.mkEnableOption "Enable PengVIn";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.pengvin.packages.${pkgs.stdenv.hostPlatform.system}.default;
      description = "PengVIn package.";
    };
  };

  config = lib.mkIf (config.modules.gaming.enable && cfg.enable) {
    home.packages = [cfg.package];

    xdg.desktopEntries = {
      pengvin = {
        name = "PengVIn Launcher";
        comment = "Set up and run the title";
        exec = "${lib.getExe cfg.package} gui";
        icon = "pengvin";
        categories = ["Game"];
        terminal = false;
        settings.StartupWMClass = "pengvin";
      };
      pengvin-title = {
        name = "PengVIn Title";
        exec = "${lib.getExe cfg.package} run";
        icon = "pengvin-title";
        noDisplay = true;
        terminal = false;
        settings.StartupWMClass = "pengvin-title";
      };
    };

    xdg.dataFile = {
      "icons/hicolor/256x256/apps/pengvin.png".source = "${icons}/icon-256.png";
      "icons/hicolor/512x512/apps/pengvin.png".source = "${icons}/icon-512.png";
      "icons/hicolor/256x256/apps/pengvin-title.png".source = "${icons}/title-256.png";
      "icons/hicolor/512x512/apps/pengvin-title.png".source = "${icons}/title-512.png";
    };
  };
}
