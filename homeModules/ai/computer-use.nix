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
in {
  options.modules.ai.computer-use = {
    enable = lib.mkEnableOption "computer-use-linux MCP server for controlling the local desktop session (AT-SPI trees, screenshots, window targeting and input)";
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(config.modules.ai.virtual-display.enable && config.modules.ai.virtual-display.mcp.enable);
        message = "modules.ai.computer-use conflicts with modules.ai.virtual-display.mcp (both register programs.mcp.servers.desktop).";
      }
    ];

    home.packages = [pkgs.computer-use-linux];
    home.sessionVariables = accessibility_env;
    systemd.user.sessionVariables = accessibility_env;

    dconf.settings."org/gnome/desktop/interface" = {
      toolkit-accessibility = true;
    };

    programs.mcp.servers.desktop = {
      command = lib.getExe pkgs.computer-use-linux;
      args = ["mcp"];
    };
  };
}
