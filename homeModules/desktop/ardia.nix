{
  lib,
  pkgs,
  config,
  inputs,
  ...
}: let
  cfg = config.modules.desktop.ardia;
  package = inputs.ardia.packages.${pkgs.stdenv.hostPlatform.system}.default;
  jsonFormat = pkgs.formats.json {};
in {
  options.modules.desktop.ardia = {
    enable = lib.mkEnableOption "Enable ardia";
    mcp.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Register the Ardia browser MCP server in the shared programs.mcp.servers registry.";
    };
  };
  config = lib.mkIf cfg.enable {
    home.packages = [package];

    xdg.configFile."ardia/config/config.json".source = jsonFormat.generate "ardia-config.json" {
      "$schema" = "./config.schema.json";
      settings = {
        language = "en";
        restoreSession = true;
        autoHideTabs = true;
        minimalismMode = true;
        commandBarPlacement = "centredOnClick";
        newTabOpens = "commandBar";
        pageFrame = 0;
        borderlessMode = true;
        tabCornerRadius = 0;
        fadeUnloadedTabs = true;
        bookmarksBar = "never";
        bookmarksImportDismissed = true;
        warnBeforeQuitting = true;
        shortcuts = {
          toggleMinimalism = "alt+c";
          toggleSidebar = "alt+b";
          savePage = "ctrl+s";
          "std:quit:" = "";
        };
      };
    };

    programs.mcp.servers.ardia = lib.mkIf cfg.mcp.enable {
      command = lib.getExe' package "ardia-cli";
      args = ["mcp"];
    };
  };
}
