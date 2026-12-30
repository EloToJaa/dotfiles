{
  pkgs,
  lib,
  config,
  ...
}: let
  cfg = config.modules.core.gnome;
in {
  options.modules.core.gnome = {
    enable = lib.mkEnableOption "Enable gnome module";
  };
  config = lib.mkIf (config.modules.core.enable && cfg.enable) {
    programs = {
      seahorse.enable = true;
      dconf.enable = true;
    };

    security.polkit.enable = true;
    services = {
      gnome = {
        at-spi2-core.enable = true;
        gnome-keyring.enable = true;
        tinysparql.enable = true;
      };
      gvfs.enable = true;
      logind.settings.Login = {
        # don't shutdown when power button is short-pressed
        HandlePowerKey = "ignore";
      };

      dbus = {
        enable = true;
        packages = with pkgs.unstable; [
          gcr_3
          gnome-settings-daemon
        ];
      };
    };
  };
}
