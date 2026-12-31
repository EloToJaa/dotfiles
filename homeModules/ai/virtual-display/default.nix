{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.virtual-display;
  jsonFormat = pkgs.formats.json {};

  tigervnc_pkg =
    if cfg.gpu.enable
    then
      pkgs.tigervnc.overrideAttrs (old: {
        postBuild = builtins.replaceStrings ["--disable-dri3"] ["--enable-dri3"] old.postBuild;
      })
    else pkgs.tigervnc;

  openbox_theme_data = pkgs.runCommand "virtual-display-openbox-theme" {} ''
    mkdir -p "$out/themes/VirtualDisplay/openbox-3"
    cp ${./openbox/themerc} "$out/themes/VirtualDisplay/openbox-3/themerc"
  '';

  daemon_config = jsonFormat.generate "virtual-display-daemon.json" {
    inherit (cfg) width height depth;
    base_display = cfg.baseDisplay;
    base_vnc_port = cfg.vnc.basePort;
    max_screens = cfg.maxScreens;
    idle_ttl = cfg.idleTtl;
    gpu_mode =
      if cfg.gpu.enable
      then "auto"
      else "off";
    accessibility = cfg.accessibility.enable;
    vnc_password_file = cfg.vnc.passwordFile;
    novnc_dir =
      if cfg.vnc.enable
      then "${pkgs.novnc}/share/webapps/novnc"
      else null;
    portal_html =
      if cfg.vnc.enable
      then "${./index.html}"
      else null;
    novnc_base_url =
      if cfg.vnc.baseUrl != null
      then cfg.vnc.baseUrl
      else if cfg.vnc.enable
      then "http://127.0.0.1:${toString cfg.vnc.webPort}"
      else null;
    openbox_config = "${./openbox/rc.xml}";
    openbox_data_dir = "${openbox_theme_data}";
    tint2_config = "${./tint2rc}";
    wallpaper =
      if cfg.wallpaper != null
      then "${cfg.wallpaper}"
      else null;
    xvnc_bin = "${tigervnc_pkg}/bin/Xvnc";
    openbox_bin = lib.getExe' pkgs.openbox "openbox";
    tint2_bin = lib.getExe' pkgs.tint2 "tint2";
    feh_bin = lib.getExe' pkgs.feh "feh";
    dbus_daemon_bin = "${pkgs.dbus}/bin/dbus-daemon";
    at_spi_bus_launcher_bin = "${pkgs.at-spi2-core}/libexec/at-spi-bus-launcher";
    at_spi_registryd_bin = "${pkgs.at-spi2-core}/libexec/at-spi2-registryd";
    chrome_bin =
      if cfg.chrome.enable
      then lib.getExe cfg.chrome.package
      else "chromium";
    chrome_extra_args = cfg.chrome.extraArgs;
    openssl_bin = lib.getExe pkgs.openssl;
    silent_viewer = true;
    memory_max = cfg.memory.max;
    memory_swap_max = cfg.memory.swapMax;
    systemd_run_bin = "${pkgs.systemd}/bin/systemd-run";
    systemctl_bin = "${pkgs.systemd}/bin/systemctl";
    env_bin = lib.getExe' pkgs.coreutils "env";
  };

  virtual_display_cli = pkgs.writeShellScriptBin "virtual-display" ''
    exec ${lib.getExe pkgs.python3} ${./daemon.py} "$@"
  '';

  virtual_display_mcp = pkgs.writeShellScriptBin "virtual-display-mcp" ''
    exec ${lib.getExe pkgs.python3} ${./mcp_wrapper.py} \
      -- ${lib.getExe pkgs.computer-use-linux} mcp "$@"
  '';
in {
  options.modules.ai.virtual-display = {
    enable = lib.mkEnableOption "Per-session virtual X11 desktops (TigerVNC Xvnc + Openbox + tint2 + feh) for concurrent AI agents";
    width = lib.mkOption {
      type = lib.types.int;
      default = 1440;
      description = "Screen width in pixels.";
    };
    height = lib.mkOption {
      type = lib.types.int;
      default = 900;
      description = "Screen height in pixels.";
    };
    depth = lib.mkOption {
      type = lib.types.int;
      default = 24;
      description = "Color depth in bits per pixel.";
    };
    baseDisplay = lib.mkOption {
      type = lib.types.int;
      default = 100;
      description = "First X display number allocated to private agent screens.";
    };
    maxScreens = lib.mkOption {
      type = lib.types.int;
      default = 40;
      description = "Maximum number of concurrent private agent screens.";
    };
    idleTtl = lib.mkOption {
      type = lib.types.int;
      default = 1800;
      description = "Seconds a private screen remains alive after its last client disconnects.";
    };
    memory = {
      max = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "6G";
        description = "Per-screen systemd cgroup v2 MemoryMax limit so a runaway browser only kills its own screen. Set null to disable.";
      };
      swapMax = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "1G";
        description = "Per-screen systemd cgroup v2 MemorySwapMax limit. Set null to disable.";
      };
    };
    gpu.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable DRI3 GPU rendering in Xvnc when an accessible /dev/dri/renderD* node is present, falling back to software rendering otherwise.";
    };
    wallpaper = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = ../../desktop/wallpapers/wallpapers/others/night.jpg;
      description = "Wallpaper image applied to each virtual display with feh.";
    };
    chrome = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install Chrome/Chromium and launch it with an isolated profile directory per screen.";
      };
      package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.chromium;
        defaultText = lib.literalExpression "pkgs.chromium";
        description = "Chrome/Chromium package used for per-screen browser sessions.";
      };
      extraArgs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Extra command-line flags passed when launching Chrome on a virtual screen.";
      };
    };
    vnc = {
      enable = lib.mkEnableOption "noVNC/websockify web portal to inspect any active private screen from a browser";
      basePort = lib.mkOption {
        type = lib.types.port;
        default = 5910;
        description = "Base localhost VNC port; screen slot N listens on basePort + N.";
      };
      webPort = lib.mkOption {
        type = lib.types.port;
        default = 6080;
        description = "noVNC (websockify) HTTP port, bound to 127.0.0.1 only.";
      };
      baseUrl = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "External base URL of the noVNC web portal, used in screen_info links.";
      };
      passwordFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "VNC password file in vncpasswd format. When null, VNC accepts unauthenticated localhost connections only.";
      };
    };
    accessibility.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run an isolated D-Bus session and AT-SPI accessibility bus/registry per screen so
        concurrent agents can inspect widget trees without seeing each other's windows.
      '';
    };
    mcp.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Wrap `modules.ai.computer-use`'s `desktop` MCP server so each agent session lazily
        acquires its own private screen and gets `screen_info`, `open_chrome`, `launch_app`,
        and `close_screen` tools alongside screenshot, mouse, keyboard, and AT-SPI control.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    fonts.fontconfig.enable = true;

    home.packages =
      [
        virtual_display_cli
        virtual_display_mcp
        pkgs.dejavu_fonts
        pkgs.xdotool
        pkgs.xclip
        pkgs.scrot
        pkgs.wmctrl
        pkgs.xorg.xwininfo
        pkgs.xorg.xprop
      ]
      ++ lib.optional cfg.chrome.enable cfg.chrome.package;

    modules.ai.computer-use = lib.mkIf cfg.mcp.enable {
      enable = true;
      accessibility.enable = lib.mkDefault false;
      indicator.enable = lib.mkDefault false;
    };

    programs.mcp.servers.desktop = lib.mkIf cfg.mcp.enable {
      command = lib.getExe virtual_display_mcp;
      args = [];
    };

    systemd.user.services = {
      t3code = lib.mkIf config.modules.ai.t3-code.service.enable {
        Service.Environment = [
          "VIRTUAL_DISPLAY_SOCKET=%t/virtual-display/daemon.sock"
        ];
      };

      virtual-display-daemon = {
        Unit.Description = "Per-session virtual X11 display daemon (TigerVNC + Openbox + tint2)";
        Service = {
          Environment = [
            "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
          ];
          ExecStart = "${lib.getExe virtual_display_cli} serve --config ${daemon_config}";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      virtual-display-novnc = lib.mkIf cfg.vnc.enable {
        Unit = {
          Description = "noVNC/websockify web portal for virtual displays";
          Requires = ["virtual-display-daemon.service"];
          After = ["virtual-display-daemon.service"];
          PartOf = ["virtual-display-daemon.service"];
        };
        Service = {
          ExecStartPre = "${lib.getExe' pkgs.coreutils "mkdir"} -p -m 0700 %t/virtual-display %t/virtual-display/tokens %t/virtual-display/web";
          ExecStart = lib.escapeShellArgs [
            "${pkgs.python3Packages.websockify}/bin/websockify"
            "--web"
            "%t/virtual-display/web"
            "--token-plugin"
            "TokenFile"
            "--token-source"
            "%t/virtual-display/tokens"
            "127.0.0.1:${toString cfg.vnc.webPort}"
          ];
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };
    };
  };
}
