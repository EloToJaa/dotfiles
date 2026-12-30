{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.virtual-display;
  display = ":${toString cfg.displayNumber}";
  resolution = "${toString cfg.width}x${toString cfg.height}x24";
  vnc_target = "127.0.0.1:${toString cfg.vnc.port}";
  # Environment every process on the display needs; apps must also opt in to AT-SPI
  session_env =
    {
      DISPLAY = display;
      XDG_SESSION_TYPE = "x11";
    }
    // lib.optionalAttrs cfg.accessibility.enable {
      GTK_A11Y = "atspi";
      QT_LINUX_ACCESSIBILITY_ALWAYS_ON = "1";
    };
  env_list = lib.mapAttrsToList (name: value: "${name}=${value}") session_env;
  display_requires = {
    Requires = ["xvfb.service"];
    After = ["xvfb.service"];
    PartOf = ["xvfb.service"];
  };
  use_primary_mcp = cfg.mcp.enable && cfg.mcp.serverName == "desktop";
  use_isolated_mcp = cfg.mcp.enable && cfg.mcp.serverName != "desktop";
  a11y_active =
    cfg.accessibility.enable
    || (config.modules.ai.computer-use.enable && config.modules.ai.computer-use.accessibility.enable);

  # computer-use-linux re-hydrates empty DESKTOP_ENV_KEYS from the parent process or
  # systemd user env, except WAYLAND_DISPLAY when XDG_SESSION_TYPE=x11 and DISPLAY are set.
  # Pin desktop names to openbox and shadow UMBRIEL_SOCKET so the isolated server never
  # falls back to the host Wayland compositor.
  mcp_wrapper = pkgs.writeShellScript "computer-use-virtual-display" ''
    exec env \
      -u WAYLAND_DISPLAY \
      -u NIRI_SOCKET \
      -u HYPRLAND_INSTANCE_SIGNATURE \
      -u SWAYSOCK \
      -u I3SOCK \
      ${lib.escapeShellArgs [
      "UMBRIEL_SOCKET=/dev/null"
      "DISPLAY=${display}"
      "XDG_SESSION_TYPE=x11"
      "XDG_CURRENT_DESKTOP=openbox"
      "XDG_SESSION_DESKTOP=openbox"
      "DESKTOP_SESSION=openbox"
      "COMPUTER_USE_LINUX_SCREENSHOT_BACKEND=x11"
      "COMPUTER_USE_LINUX_INDICATOR=0"
      (lib.getExe pkgs.computer-use-linux)
    ]} "$@"
  '';

  run_helper = pkgs.writeShellScriptBin "virtual-display-run" ''
    exec env \
      -u WAYLAND_DISPLAY \
      -u UMBRIEL_SOCKET \
      -u NIRI_SOCKET \
      -u HYPRLAND_INSTANCE_SIGNATURE \
      -u SWAYSOCK \
      -u I3SOCK \
      -u EGL_PLATFORM \
      -u NIXOS_OZONE_WL \
      -u XAUTHORITY \
      ${lib.escapeShellArgs (
      [
        "DISPLAY=${display}"
        "XDG_SESSION_TYPE=x11"
        "XDG_CURRENT_DESKTOP=openbox"
        "XDG_SESSION_DESKTOP=openbox"
        "DESKTOP_SESSION=openbox"
        "GDK_BACKEND=x11"
        "QT_QPA_PLATFORM=xcb"
        "SDL_VIDEODRIVER=x11"
        "CLUTTER_BACKEND=x11"
        "MOZ_ENABLE_WAYLAND=0"
        "ANKI_WAYLAND=0"
        "ELECTRON_OZONE_PLATFORM_HINT=x11"
      ]
      ++ lib.optionals a11y_active [
        "GTK_A11Y=atspi"
        "QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1"
      ]
    )} "$@"
  '';
in {
  options.modules.ai.virtual-display = {
    enable = lib.mkEnableOption "Headless X11 desktop (Xvfb + openbox) so agents can run and test desktop apps";
    exportSessionEnv = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Export DISPLAY, XDG_SESSION_TYPE and accessibility variables to home.sessionVariables
        and t3code.service. Disable when running alongside a live desktop session.
      '';
    };
    displayNumber = lib.mkOption {
      type = lib.types.int;
      default = 99;
      description = "X display number.";
    };
    width = lib.mkOption {
      type = lib.types.int;
      default = 1920;
      description = "Screen width in pixels.";
    };
    height = lib.mkOption {
      type = lib.types.int;
      default = 1080;
      description = "Screen height in pixels.";
    };
    vnc = {
      enable = lib.mkEnableOption "x11vnc plus a noVNC web client so the desktop can be used from a browser";
      port = lib.mkOption {
        type = lib.types.port;
        default = 5999;
        description = "VNC port, bound to 127.0.0.1 only.";
      };
      webPort = lib.mkOption {
        type = lib.types.port;
        default = 6080;
        description = "noVNC (websockify) HTTP port, bound to 127.0.0.1 only.";
      };
      passwordFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Password file in x11vnc `-storepasswd` format. When null, VNC has no password and must only be reachable through a trusted tunnel.";
      };
    };
    accessibility.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run the AT-SPI accessibility bus and registry so agents can read apps' widget trees
        instead of guessing pixel coordinates. Disable on desktop hosts where the session
        already runs at-spi-dbus-bus.service.
      '';
    };
    mcp = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Register a `computer-use-linux` MCP server bound to this virtual display so agents get
          screenshots, AT-SPI trees, window targeting and input in the shared `programs.mcp.servers`
          registry.
        '';
      };
      serverName = lib.mkOption {
        type = lib.types.str;
        default = "desktop";
        description = ''
          Name of the MCP server registered in `programs.mcp.servers`. Use a distinct name (such as
          `virtual-desktop`) when running alongside a live desktop session's `desktop` MCP server.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Tools agents use to drive and inspect the display
    home.packages =
      (with pkgs; [
        xdotool
        xclip
        scrot
        wmctrl
        xwininfo
        xprop
      ])
      ++ [run_helper]
      ++ lib.optional use_isolated_mcp pkgs.computer-use-linux;

    home.sessionVariables = lib.mkIf cfg.exportSessionEnv session_env;

    # Agents inherit nothing from a login session, so pass the display env to the MCP server
    modules.ai.computer-use = lib.mkIf use_primary_mcp {
      enable = true;
      accessibility.enable = lib.mkDefault false;
      indicator.enable = lib.mkDefault false; # no GNOME or wlr-layer-shell overlay on Xvfb/openbox
      env = session_env;
    };

    programs.mcp.servers = lib.mkIf use_isolated_mcp {
      ${cfg.mcp.serverName} = {
        command = "${mcp_wrapper}";
        args = ["mcp"];
      };
    };

    systemd.user.services = {
      # Agents started by the T3 Code backend inherit the display
      t3code = lib.mkIf (cfg.exportSessionEnv && config.modules.ai.t3-code.service.enable) {
        Service.Environment = env_list;
      };

      at-spi-bus = lib.mkIf cfg.accessibility.enable {
        Unit = {Description = "AT-SPI accessibility bus for ${display}";} // display_requires;
        Service = {
          Environment = ["DISPLAY=${display}"];
          ExecStart = "${pkgs.at-spi2-core}/libexec/at-spi-bus-launcher --launch-immediately";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      at-spi-registry = lib.mkIf cfg.accessibility.enable {
        Unit = {
          Description = "AT-SPI registry for ${display}";
          Requires = ["at-spi-bus.service"];
          After = ["at-spi-bus.service"];
          PartOf = ["xvfb.service"];
        };
        Service = {
          Environment = ["DISPLAY=${display}"];
          ExecStart = "${pkgs.at-spi2-core}/libexec/at-spi2-registryd --use-gnome-session";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      xvfb = {
        Unit.Description = "Virtual X11 framebuffer (${display})";
        Service = {
          ExecStart = "${pkgs.xvfb}/bin/Xvfb ${display} -screen 0 ${resolution} -nolisten tcp";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      openbox = {
        Unit = {Description = "Openbox window manager on ${display}";} // display_requires;
        Service = {
          Environment = ["DISPLAY=${display}"];
          ExecStart = lib.getExe' pkgs.openbox "openbox";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      x11vnc = lib.mkIf cfg.vnc.enable {
        Unit = {Description = "VNC server for ${display}";} // display_requires;
        Service = {
          ExecStart = lib.escapeShellArgs (
            [
              (lib.getExe pkgs.x11vnc)
              "-display"
              display
              "-localhost"
              "-rfbport"
              (toString cfg.vnc.port)
              "-forever"
              "-shared"
              "-noxdamage"
            ]
            ++ (
              if cfg.vnc.passwordFile == null
              then ["-nopw"]
              else ["-rfbauth" (toString cfg.vnc.passwordFile)]
            )
          );
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      novnc = lib.mkIf cfg.vnc.enable {
        Unit = {Description = "noVNC web client for ${display}";} // display_requires;
        Service = {
          ExecStart = lib.escapeShellArgs [
            "${pkgs.python3Packages.websockify}/bin/websockify"
            "--web"
            "${pkgs.novnc}/share/webapps/novnc"
            "127.0.0.1:${toString cfg.vnc.webPort}"
            vnc_target
          ];
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };
    };
  };
}
