{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.computer-use;
  accessibility_env = {
    GTK_A11Y = "atspi";
    QT_LINUX_ACCESSIBILITY_ALWAYS_ON = "1";
  };
  mcp_env =
    cfg.env
    // lib.optionalAttrs (!cfg.indicator.enable) {
      COMPUTER_USE_LINUX_INDICATOR = "0";
    };
in {
  options.modules.ai.computer-use = {
    enable = lib.mkEnableOption "computer-use-linux MCP server (AT-SPI trees, screenshots, window targeting and input)";
    accessibility.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable GNOME toolkit-accessibility via dconf and export AT-SPI environment variables for GTK and Qt apps.";
    };
    indicator.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Show the on-screen activity indicator overlay during agent actions (requires GNOME or a wlr-layer-shell Wayland compositor).";
    };
    env = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {};
      description = "Extra environment variables passed to the computer-use-linux MCP server.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [pkgs.computer-use-linux];

    home.sessionVariables = lib.mkIf cfg.accessibility.enable accessibility_env;
    systemd.user.sessionVariables = lib.mkIf cfg.accessibility.enable accessibility_env;

    dconf.settings = lib.mkIf cfg.accessibility.enable {
      "org/gnome/desktop/interface".toolkit-accessibility = true;
    };

    programs.mcp.servers.desktop =
      {
        command = lib.mkDefault (lib.getExe pkgs.computer-use-linux);
        args = lib.mkDefault ["mcp"];
      }
      // lib.optionalAttrs (mcp_env != {}) {
        env = mcp_env;
      };
  };
}
