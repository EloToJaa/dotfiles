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
  use_isolated_dbus = !cfg.exportSessionEnv;
  dbus_runtime_dir = "virtual-display-${toString cfg.displayNumber}";
  dbus_systemd_address = "unix:path=%t/${dbus_runtime_dir}/bus";
  dbus_requires = lib.optionalAttrs use_isolated_dbus {
    Requires = ["xvfb.service" "virtual-display-dbus.service"];
    After = ["xvfb.service" "virtual-display-dbus.service"];
    PartOf = ["xvfb.service" "virtual-display-dbus.service"];
  };
  dbus_config = pkgs.writeText "virtual-display-dbus.conf" ''
    <!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
     "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
    <busconfig>
      <type>session</type>
      <keep_umask/>
      <listen>unix:tmpdir=/tmp</listen>
      <auth>EXTERNAL</auth>
      <policy context="default">
        <allow send_destination="*" eavesdrop="true"/>
        <allow eavesdrop="true"/>
        <allow own="*"/>
      </policy>
    </busconfig>
  '';
  wait_for_dbus = pkgs.writeShellScript "virtual-display-wait-dbus" ''
    socket="''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}/${dbus_runtime_dir}/bus"
    for _ in $(${pkgs.coreutils}/bin/seq 1 50); do
      [ -S "$socket" ] && exit 0
      ${pkgs.coreutils}/bin/sleep 0.1
    done
    exit 1
  '';
  enable_isolated_atspi = pkgs.writeShellScript "virtual-display-enable-atspi" ''
    bus="unix:path=''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}/${dbus_runtime_dir}/bus"
    busctl=${lib.escapeShellArg (lib.getExe' pkgs.systemd "busctl")}
    for _ in $(${pkgs.coreutils}/bin/seq 1 50); do
      if "$busctl" --address="$bus" set-property org.a11y.Bus /org/a11y/bus org.a11y.Status IsEnabled b true 2>/dev/null; then
        exit 0
      fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done
    exit 1
  '';
  use_primary_mcp = cfg.mcp.enable && cfg.mcp.serverName == "desktop" && !use_isolated_dbus;
  use_isolated_mcp = cfg.mcp.enable && !use_primary_mcp;
  a11y_active =
    cfg.accessibility.enable
    || (!use_isolated_dbus && config.modules.ai.computer-use.enable && config.modules.ai.computer-use.accessibility.enable);

  # computer-use-linux re-hydrates empty DESKTOP_ENV_KEYS from the parent process or
  # systemd user env, except WAYLAND_DISPLAY when XDG_SESSION_TYPE=x11 and DISPLAY are set.
  # Pin desktop names to openbox, shadow UMBRIEL_SOCKET, and use the isolated session bus
  # so neither windowing nor AT-SPI reaches the host Wayland session.
  mcp_wrapper = pkgs.writeShellScript "computer-use-virtual-display" ''
    dbus_args=()
    ${lib.optionalString use_isolated_dbus ''
      runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}"
      dbus_args=("DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime_dir/${dbus_runtime_dir}/bus")
    ''}
    exec env \
      -u WAYLAND_DISPLAY \
      -u NIRI_SOCKET \
      -u HYPRLAND_INSTANCE_SIGNATURE \
      -u SWAYSOCK \
      -u I3SOCK \
      -u AT_SPI_BUS_ADDRESS \
      "''${dbus_args[@]}" \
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

  # Give Chromium-based browsers an isolated user-data-dir under XDG_STATE_HOME when running
  # alongside a live session so launches never hand off to a live browser's SingletonSocket.
  run_helper = pkgs.writeShellScriptBin "virtual-display-run" ''
    dbus_args=()
    profile_env=()
    cmd=()
    ${lib.optionalString use_isolated_dbus ''
      runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}"
      dbus_args=("DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime_dir/${dbus_runtime_dir}/bus")
      profile_root="''${XDG_STATE_HOME:-$HOME/.local/state}/${dbus_runtime_dir}/profiles"

      has_user_data_dir=0
      for arg in "$@"; do
        case "$arg" in
          --) break ;;
          --user-data-dir|--user-data-dir=*)
            has_user_data_dir=1
            break
            ;;
        esac
      done

      if [ "$#" -gt 0 ]; then
        cmd_path="$1"
        shift
        cmd_name="$(${pkgs.coreutils}/bin/basename "$cmd_path")"
        case "$cmd_name" in
          chromium|chromium-browser|google-chrome|google-chrome-*|brave|brave-browser|brave-browser-*|helium|helium-browser|vivaldi|vivaldi-*|microsoft-edge|microsoft-edge-*|opera|ungoogled-chromium)
            browser_profile="''${CHROME_USER_DATA_DIR:-$profile_root/$cmd_name}"
            if [ "$has_user_data_dir" -eq 0 ]; then
              ${pkgs.coreutils}/bin/mkdir -p "$browser_profile"
              profile_env=("CHROME_USER_DATA_DIR=$browser_profile")
              cmd=("$cmd_path" "--user-data-dir=$browser_profile" "$@")
            else
              cmd=("$cmd_path" "$@")
            fi
            ;;
          *)
            default_chrome_profile="''${CHROME_USER_DATA_DIR:-$profile_root/chromium}"
            ${pkgs.coreutils}/bin/mkdir -p "$default_chrome_profile"
            profile_env=("CHROME_USER_DATA_DIR=$default_chrome_profile")
            cmd=("$cmd_path" "$@")
            ;;
        esac
      fi
    ''}
    ${lib.optionalString (!use_isolated_dbus) ''
      cmd=("$@")
    ''}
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
      -u AT_SPI_BUS_ADDRESS \
      "''${dbus_args[@]}" \
      "''${profile_env[@]}" \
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
    )} "''${cmd[@]}"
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
        instead of guessing pixel coordinates. When exportSessionEnv is false, they run on
        the virtual display's isolated D-Bus session bus without colliding with the host session.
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

      virtual-display-dbus = lib.mkIf use_isolated_dbus {
        Unit = {
          Description = "Isolated D-Bus session bus for ${display}";
          PartOf = ["xvfb.service"];
        };
        Service = {
          RuntimeDirectory = dbus_runtime_dir;
          RuntimeDirectoryMode = "0700";
          ExecStart = lib.escapeShellArgs [
            (lib.getExe' pkgs.dbus "dbus-daemon")
            "--config-file=${dbus_config}"
            "--nofork"
            "--nopidfile"
            "--address=${dbus_systemd_address}"
          ];
          ExecStartPost = "${wait_for_dbus}";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["default.target"];
      };

      at-spi-bus = lib.mkIf cfg.accessibility.enable {
        Unit =
          {Description = "AT-SPI accessibility bus for ${display}";}
          // (
            if use_isolated_dbus
            then dbus_requires
            else display_requires
          );
        Service =
          {
            Environment =
              ["DISPLAY=${display}"]
              ++ lib.optional use_isolated_dbus "DBUS_SESSION_BUS_ADDRESS=${dbus_systemd_address}";
            ExecStart = "${pkgs.at-spi2-core}/libexec/at-spi-bus-launcher --launch-immediately";
            Restart = "always";
            RestartSec = 2;
          }
          // lib.optionalAttrs use_isolated_dbus {
            UnsetEnvironment = ["WAYLAND_DISPLAY" "AT_SPI_BUS_ADDRESS"];
            ExecStartPost = "${enable_isolated_atspi}";
          };
        Install.WantedBy = ["default.target"];
      };

      at-spi-registry = lib.mkIf cfg.accessibility.enable {
        Unit = {
          Description = "AT-SPI registry for ${display}";
          Requires = ["at-spi-bus.service"] ++ lib.optional use_isolated_dbus "virtual-display-dbus.service";
          After = ["at-spi-bus.service"] ++ lib.optional use_isolated_dbus "virtual-display-dbus.service";
          PartOf = ["xvfb.service"] ++ lib.optional use_isolated_dbus "virtual-display-dbus.service";
        };
        Service =
          {
            Environment =
              ["DISPLAY=${display}"]
              ++ lib.optional use_isolated_dbus "DBUS_SESSION_BUS_ADDRESS=${dbus_systemd_address}";
            ExecStart = "${pkgs.at-spi2-core}/libexec/at-spi2-registryd --use-gnome-session";
            Restart = "always";
            RestartSec = 2;
          }
          // lib.optionalAttrs use_isolated_dbus {
            UnsetEnvironment = ["WAYLAND_DISPLAY" "AT_SPI_BUS_ADDRESS"];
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
        Unit =
          {Description = "Openbox window manager on ${display}";}
          // (
            if use_isolated_dbus
            then dbus_requires
            else display_requires
          );
        Service =
          {
            Environment =
              ["DISPLAY=${display}"]
              ++ lib.optional use_isolated_dbus "DBUS_SESSION_BUS_ADDRESS=${dbus_systemd_address}";
            ExecStart = lib.getExe' pkgs.openbox "openbox";
            Restart = "always";
            RestartSec = 2;
          }
          // lib.optionalAttrs use_isolated_dbus {
            UnsetEnvironment = ["WAYLAND_DISPLAY"];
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
