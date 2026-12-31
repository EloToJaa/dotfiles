{
  lib,
  pkgs,
  config,
  inputs,
  ...
}: let
  cfg = config.modules.desktop.ardia;
  jsonFormat = pkgs.formats.json {};

  mkThemeColors = p: {
    accent = p.blue;
    formAccent = p.blue;
    formAccentPressed = p.sapphire;
    onPrimary = p.onPrimary;
    panel = p.base;
    panelBorder = p.surface0;
    divider = p.surface0;
    popoverFill = p.mantle;
    popoverBorder = p.surface1;
    toastFill = p.mantle;
    tooltipFill = p.crust;
    tooltipRing = p.surface1;
    tooltipText = p.text;
    textPrimary = p.text;
    textTab = p.subtext1;
    textSecondary = p.subtext0;
    textTertiary = p.overlay1;
    iconDisabled = p.overlay0;
    placeholder = p.overlay1;
    tabSelected = p.surface0;
    tabSelectedText = p.text;
    tabPressed = p.surface1;
    pinnedResting = p.mantle;
    pinnedRestingStroke = p.surface0;
    pinnedSelectedFill = p.surface0;
    pinnedSelectedOutline = p.blue;
    toolbarHover = p.surface0;
    toolbarPressed = p.surface1;
    urlPill = p.mantle;
    rowSelected = p.surface0;
    commandBarSelected = p.surface0;
    commandBarHover = p.surface1;
    field = p.mantle;
    fieldBorder = p.surface1;
    control = p.surface0;
    controlHover = p.surface1;
    controlPressed = p.surface2;
    controlBorder = p.surface1;
    switchOff = p.surface1;
    toggleOff = p.surface1;
    destructive = p.red;
    warning = p.yellow;
    success = p.green;
    badgeFill = p.blue;
    progressTrack = p.surface0;
    groupFill = p.mantle;
    groupBorder = p.surface0;
  };

  catppuccinMocha = {
    base = "#1e1e2e";
    mantle = "#181825";
    crust = "#11111b";
    surface0 = "#313244";
    surface1 = "#45475a";
    surface2 = "#585b70";
    overlay0 = "#6c7086";
    overlay1 = "#7f849c";
    subtext0 = "#a6adc8";
    subtext1 = "#bac2de";
    text = "#cdd6f4";
    blue = "#89b4fa";
    sapphire = "#74c7ec";
    red = "#f38ba8";
    yellow = "#f9e2af";
    green = "#a6e3a1";
    onPrimary = "#11111b";
  };

  catppuccinLatte = {
    base = "#eff1f5";
    mantle = "#e6e9ef";
    crust = "#dce0e8";
    surface0 = "#ccd0da";
    surface1 = "#bcc0cc";
    surface2 = "#acb0be";
    overlay0 = "#9ca0b0";
    overlay1 = "#8c8fa1";
    subtext0 = "#6c6f85";
    subtext1 = "#5c5f77";
    text = "#4c4f69";
    blue = "#1e66f5";
    sapphire = "#209fb5";
    red = "#d20f39";
    yellow = "#df8e1d";
    green = "#40a02b";
    onPrimary = "#eff1f5";
  };
in {
  options.modules.desktop.ardia = {
    enable = lib.mkEnableOption "Enable ardia";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.ardia.packages.${pkgs.stdenv.hostPlatform.system}.default;
      description = "Ardia browser package.";
    };
    mcp.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Register the Ardia browser MCP server in the shared programs.mcp.servers registry.";
    };
  };
  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package];

    xdg.configFile."ardia/themes/catppuccin-mocha.json".source = jsonFormat.generate "ardia-catppuccin-mocha.json" {
      "$schema" = "../theme.schema.json";
      dark = mkThemeColors catppuccinMocha;
      light = mkThemeColors catppuccinLatte;
    };

    xdg.configFile."ardia/config.json".source = jsonFormat.generate "ardia-config.json" {
      "$schema" = "./config.schema.json";
      theme = "catppuccin-mocha";
      settings = {
        language = "en";
        restoreSession = true;
        restoreTabsUnloaded = true;
        tabLayout = "sidebar";
        sidebarSide = "left";
        sidebarWidth = 190;
        autoHideTabs = false;
        minimalismMode = false;
        minimalismPinnedIcons = "logos";
        addressBar = "sidebar";
        addressBarButtons = "always";
        newTabPosition = "top";
        newTabButtonPosition = "top";
        balancedTopApps = true;
        showFullUrl = true;
        windowButtons = "hidden";
        adaptiveDarkMode = true;
        commandBarPlacement = "centredOnClick";
        newTabOpens = "commandBar";
        pageFrame = 0;
        borderlessMode = true;
        tabCornerRadius = 0;
        fadeUnloadedTabs = true;
        bookmarksBar = "never";
        bookmarksImportDismissed = true;
        warnBeforeQuitting = true;
        autoPictureInPicture = false;
        undoReopensClosedTab = true;
        openLinksInLittleArdia = false;
        middleClickAutoscroll = true;
        switchToExistingTab = "sameWindow";
        newTabLinksOpenIn = "tab";
        shortcuts = {
          toggleMinimalism = "alt+c";
          toggleSidebar = "ctrl+b";
          toggleAdaptiveDarkModeForSite = "ctrl+alt+d";
          savePage = "ctrl+s";
        };
      };
    };

    programs.mcp.servers.ardia = lib.mkIf cfg.mcp.enable {
      command = lib.getExe' cfg.package "ardia-cli";
      args = ["mcp"];
    };
  };
}
