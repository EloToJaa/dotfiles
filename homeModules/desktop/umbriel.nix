{
  lib,
  config,
  pkgs,
  settings,
  ...
}: let
  inherit (settings) keyboardLayout discord;
  cfg = config.modules.desktop.umbriel;

  screenshot_dir = "${config.home.homeDirectory}/Pictures/Screenshots";

  # Umbriel binds take a command line string run through the shell.
  spawn = args: "spawn ${lib.escapeShellArgs args}";
  noctalia = command: spawn (["noctalia" "msg"] ++ command);

  # Media and brightness keys keep working on the lockscreen.
  locked = {repeat ? true}: action: {
    inherit action repeat;
    allow_when_locked = true;
  };
  once = action: {
    inherit action;
    repeat = false;
  };
  cooldown = action: {
    inherit action;
    cooldown_ms = 150;
  };

  # Noctalia has no scrolling capture, so the Alt variants capture a whole
  # output picked on screen. The target goes after the options.
  screenshotModes = {
    region = {
      command = "screenshot-region";
      target = [];
    };
    window = {
      command = "screenshot-window";
      target = [];
    };
    full = {
      command = "screenshot-fullscreen";
      target = ["pick"];
    };
  };
  screenshotWith = options: mode: let
    inherit (screenshotModes.${mode}) command target;
  in
    noctalia ([command "--no-annotate" "--save-to-file" "--directory" screenshot_dir] ++ options ++ target);
  screenshot = screenshotWith ["--copy-to-clipboard"];
  # Save the untouched original, then hand the capture to satty, which copies
  # and saves the edited version itself (see modules.desktop.satty).
  screenshotEdit = screenshotWith [
    "--no-copy-to-clipboard"
    "--pipe-to-command"
    "--pipe-command"
    "satty --filename -"
  ];

  # Noctalia has no process list, workspace rename or color picker.
  shellBinds = {
    "Mod+Shift+Slash" = "cheatsheet-toggle";
    "Mod+Shift+d" = noctalia ["settings-toggle"];
    "Mod+Escape" = noctalia ["panel-toggle" "session"];
    "Mod+a" = noctalia ["panel-toggle" "control-center"];
    "Mod+n" = noctalia ["panel-toggle" "control-center" "notifications"];
    "Mod+g" = noctalia ["session" "lock"];
    "Mod+Shift+w" = noctalia ["panel-toggle" "wallpaper"];
    "Mod+Space" = noctalia ["panel-toggle" "launcher"];
    "Mod+Ctrl+e" = noctalia ["panel-toggle" "launcher" "/emo "];
    "Mod+v" = noctalia ["panel-toggle" "clipboard"];

    "XF86AudioRaiseVolume" = locked {} (noctalia ["volume-up" "2"]);
    "XF86AudioLowerVolume" = locked {} (noctalia ["volume-down" "2"]);
    "XF86AudioMute" = locked {repeat = false;} (noctalia ["volume-mute"]);
    "XF86AudioMicMute" = locked {repeat = false;} (noctalia ["mic-mute"]);
    "XF86AudioPause" = locked {repeat = false;} (noctalia ["media" "toggle"]);
    "XF86AudioPlay" = locked {repeat = false;} (noctalia ["media" "toggle"]);
    "XF86AudioPrev" = locked {repeat = false;} (noctalia ["media" "previous"]);
    "XF86AudioNext" = locked {repeat = false;} (noctalia ["media" "next"]);
    "Ctrl+XF86AudioRaiseVolume" = locked {} (noctalia ["media" "volume-up" "2"]);
    "Ctrl+XF86AudioLowerVolume" = locked {} (noctalia ["media" "volume-down" "2"]);
    "XF86MonBrightnessUp" = locked {} (noctalia ["brightness-up" "*" "5%"]);
    "XF86MonBrightnessDown" = locked {} (noctalia ["brightness-down" "*" "5%"]);

    "XF86Launch1" = screenshot "region";
    "Ctrl+XF86Launch1" = screenshot "window";
    "Alt+XF86Launch1" = screenshot "full";
    "Mod+XF86Launch1" = screenshotEdit "region";
    "Mod+Ctrl+XF86Launch1" = screenshotEdit "window";
    "Mod+Alt+XF86Launch1" = screenshotEdit "full";
    "Print" = screenshot "region";
    "Ctrl+Print" = screenshot "window";
    "Alt+Print" = screenshot "full";
    "Mod+Print" = screenshotEdit "region";
    "Mod+Ctrl+Print" = screenshotEdit "window";
    "Mod+Alt+Print" = screenshotEdit "full";
  };

  appBinds = {
    "Mod+p" = spawn ["sessionizer" "--desktop"];
    "Mod+Ctrl+p" = spawn ["machine-ssh" "--desktop"];
    "Mod+t" = spawn ["piper-toggle-clipboard"];
    "Mod+Shift+t" = spawn ["piper-stop-reading"];
    "Mod+d" = spawn [discord];
    # Ardia installs a CLI-only symlink at ~/.local/bin/ardia that shadows PATH.
    "Mod+b" = spawn [
      (
        if config.modules.desktop.ardia.enable
        then lib.getExe' config.modules.desktop.ardia.package "ardia"
        else "zen-beta"
      )
    ];
    "Mod+Shift+b" = spawn ["bar-visibility" "cycle"];
    "Mod+e" = spawn [
      (
        if config.modules.desktop.luciole.enable
        then "luciole"
        else "nautilus"
      )
    ];
    "Mod+s" = spawn ["spotify"];
    "Mod+Return" = once (spawn ["ghostty" "+new-window"]);
    "Mod+Shift+n" = spawn ["gnome-text-editor"];
    "Mod+w" = spawn ["jellyfin-desktop"];
    "Mod+o" = spawn ["screenshot-ocr"];
    "Mod+Shift+o" = spawn ["qr-capture"];
  };

  windowBinds = {
    "Mod+q" = once "window-close";
    "Mod+Shift+Space" = "window-toggle-floating";
    "Mod+Shift+v" = "window-focus-switch-floating";
    "Mod+f" = "window-toggle-maximize";
    "Mod+Shift+f" = "window-toggle-maximize-to-edges";
    # Closest equivalent to expanding the column to the available width.
    "Mod+Ctrl+f" = once "window-toggle-fullscreen";
    "Mod+Shift+e" = "session-quit";
    "Mod+x" = {
      action = "shortcuts-inhibit-toggle";
      allow_when_inhibited = true;
      repeat = false;
    };
    "Mod+Shift+p" = "dpms-off";

    "Mod+BracketLeft" = "window-consume-or-expel-left";
    "Mod+BracketRight" = "window-consume-or-expel-right";

    "Mod+r" = "window-cycle-primary-extent";
    "Mod+Shift+r" = "window-cycle-secondary-extent";
    "Mod+c" = "column-center";
    "Mod+Minus" = "window-modify-primary-extent -0.1";
    "Mod+Equal" = "window-modify-primary-extent +0.1";
    "Mod+Shift+Minus" = "window-modify-secondary-extent -0.1";
    "Mod+Shift+Equal" = "window-modify-secondary-extent +0.1";
  };

  navigationBinds = {
    "Mod+Tab" = once "overview-toggle";
    "Mod+Shift+Tab" = "output-focus-previous";

    "Mod+Left" = "window-focus-or-output-left";
    "Mod+Down" = "window-focus-or-workspace-down";
    "Mod+Up" = "window-focus-or-workspace-up";
    "Mod+Right" = "window-focus-or-output-right";
    "Mod+h" = "window-focus-or-output-left";
    "Mod+j" = "window-focus-or-workspace-down";
    "Mod+k" = "window-focus-or-workspace-up";
    "Mod+l" = "window-focus-or-output-right";

    "Mod+Shift+Left" = "window-move-or-output-left";
    "Mod+Shift+Down" = "window-move-or-workspace-down";
    "Mod+Shift+Up" = "window-move-or-workspace-up";
    "Mod+Shift+Right" = "window-move-or-output-right";
    "Mod+Shift+h" = "window-move-or-output-left";
    "Mod+Shift+j" = "window-move-or-workspace-down";
    "Mod+Shift+k" = "window-move-or-workspace-up";
    "Mod+Shift+l" = "window-move-or-output-right";

    "Mod+Home" = "column-focus-first";
    "Mod+End" = "column-focus-last";
    "Mod+Ctrl+Home" = "column-move-to-first";
    "Mod+Ctrl+End" = "column-move-to-last";

    "Mod+Ctrl+Left" = "output-focus-left";
    "Mod+Ctrl+Right" = "output-focus-right";
    "Mod+Ctrl+Up" = "output-focus-up";
    "Mod+Ctrl+Down" = "output-focus-down";
    "Mod+Ctrl+h" = "output-focus-left";
    "Mod+Ctrl+j" = "output-focus-down";
    "Mod+Ctrl+k" = "output-focus-up";
    "Mod+Ctrl+l" = "output-focus-right";

    "Mod+Shift+Ctrl+Left" = "column-move-to-output-left";
    "Mod+Shift+Ctrl+Down" = "column-move-to-output-down";
    "Mod+Shift+Ctrl+Up" = "column-move-to-output-up";
    "Mod+Shift+Ctrl+Right" = "column-move-to-output-right";
    "Mod+Shift+Ctrl+h" = "column-move-to-output-left";
    "Mod+Shift+Ctrl+j" = "column-move-to-output-down";
    "Mod+Shift+Ctrl+k" = "column-move-to-output-up";
    "Mod+Shift+Ctrl+l" = "column-move-to-output-right";

    "Mod+Comma" = "workspace-move-to-output-left";
    "Mod+Period" = "workspace-move-to-output-right";

    "Mod+Page_Down" = "workspace-next";
    "Mod+Page_Up" = "workspace-previous";
    "Mod+u" = "workspace-next";
    "Mod+i" = "workspace-previous";
    "Mod+Ctrl+u" = "column-move-to-workspace-next";
    "Mod+Ctrl+i" = "column-move-to-workspace-previous";

    "Mod+Shift+Page_Down" = "workspace-move-down";
    "Mod+Shift+Page_Up" = "workspace-move-up";
    "Mod+Shift+u" = "workspace-move-down";
    "Mod+Shift+i" = "workspace-move-up";

    "Mod+WheelDown" = cooldown "workspace-next";
    "Mod+WheelUp" = cooldown "workspace-previous";
    "Mod+Ctrl+WheelDown" = cooldown "column-move-to-workspace-next";
    "Mod+Ctrl+WheelUp" = cooldown "column-move-to-workspace-previous";
    "Mod+WheelRight" = "window-focus-right";
    "Mod+WheelLeft" = "window-focus-left";
    "Mod+Ctrl+WheelRight" = "column-move-right";
    "Mod+Ctrl+WheelLeft" = "column-move-left";
    "Mod+Shift+WheelDown" = "window-focus-right";
    "Mod+Shift+WheelUp" = "window-focus-left";
    "Mod+Ctrl+Shift+WheelDown" = "column-move-right";
    "Mod+Ctrl+Shift+WheelUp" = "column-move-left";
  };

  # Mod+N targets the named workspaces below (Mod+0 is workspace 10), Mod+Alt+N keeps the
  # positional switching (positions are per output, so it only reaches the first workspaces of each).
  named_workspaces = [
    {
      name = "1"; # browser
      output = "DP-1";
    }
    {
      name = "2"; # watch
      output = "DP-2";
    }
    {
      name = "3"; # terminal
      output = "DP-2";
    }
    {
      name = "4"; # misc
      output = "DP-1";
    }
    {
      name = "5"; # chat
      output = "HDMI-A-1";
    }
    {
      name = "6"; # music
      output = "HDMI-A-1";
    }
    {
      name = "7";
      output = "HDMI-A-1";
    }
    {
      name = "8";
      output = "DP-1";
      layout = {
        mode = "stacking";
        stacking.drop_zone_actions.top = "maximize";
      };
    }
    {
      name = "9";
      output = "DP-2";
    }
    {
      name = "10";
      output = "HDMI-A-1";
    }
  ];
  numbers = lib.range 1 9;
  workspaceBinds = lib.listToAttrs (
    lib.concatMap (workspace: let
      inherit (workspace) name;
      key =
        if name == "10"
        then "0"
        else name;
    in [
      (lib.nameValuePair "Mod+${key}" "workspace-switch ${name}")
      (lib.nameValuePair "Mod+Shift+${key}" "column-move-to-workspace ${name}")
    ])
    named_workspaces
    ++ lib.concatMap (n: [
      (lib.nameValuePair "Mod+Alt+${toString n}" "workspace-switch --index ${toString n}")
      (lib.nameValuePair "Mod+Alt+Shift+${toString n}" "column-move-to-workspace --index ${toString n}")
    ])
    numbers
  );

  appWorkspaces = {
    # Strings select by name; an integer would select a position.
    "^ardia$" = "1";
    "^zen-beta$" = "1";
    "^com.mitchellh.ghostty$" = "3";
    "^dev.shuv.rex-rune$" = "3";
    "^vesktop$" = "5";
    "^spotify$" = "6";
    "^com.jeffser.Nocturne$" = "6";
    "^com.obsproject.Studio$" = "4";
    "^(com.t3tools.T3Code|t3code)$" = "4";
    "^grok-bot$" = "4";
    "^org.jellyfin.JellyfinDesktop$" = "2";
  };
  # Opened maximized to the edges.
  maximizedApps = [
    "^ardia$"
    "^zen-beta$"
    "^com.mitchellh.ghostty$"
    "^mpv$"
    "^org.jellyfin.JellyfinDesktop$"
    "^spotify$"
    "^com.jeffser.Nocturne$"
    "^vesktop$"
    "^(com.t3tools.T3Code|t3code)$"
    "^grok-bot$"
    "^dev.shuv.rex-rune$"
  ];
  floatingApps = [
    "^winboat-.*"
    "^com.interversehq.qView$"
    "^org.pulseaudio.pavucontrol$"
    "^org.gnome.FileRoller$"
    "^file_progress$"
    "^confirm$"
    "^dialog$"
    "^download$"
    "^notification$"
    "^error$"
    "^confirmreset$"
  ];
in {
  options.modules.desktop.umbriel = {
    enable = lib.mkEnableOption "Enable umbriel";
  };

  config = lib.mkIf cfg.enable {
    # Umbriel is designed around the Noctalia shell, which it launches via its systemd user service
    modules.desktop.noctalia-shell.enable = lib.mkDefault true;

    programs.umbriel = {
      enable = true;
      settings = {
        # Written by the Save button of the noctalia-monitors plugin; ignored while missing.
        include.optional.files = ["~/.config/umbriel/monitors.toml"];

        general.autostart = map lib.escapeShellArgs ([
            [(lib.getExe pkgs.unstable.udiskie) "--automount" "--notify" "--smart-tray"]
            [discord]
            [(lib.getExe pkgs.unstable.valent) "--gapplication-service"]
            [(lib.getExe pkgs.unstable.ntfy-sh) "subscribe" "--from-config"]
          ]
          ++ lib.optional (with config.modules.ai.t3-code; enable && desktop.enable) ["t3code-desktop"]
          ++ lib.optional config.modules.ai.grok-bot.enable ["grok-bot"]
          ++ lib.optional (with config.modules.home.rex; enable && client.enable) ["rex-rune"]);

        input = {
          keyboard = {
            layout = keyboardLayout;
            # Alt+Caps switches layout and Menu is the Compose key.
            options = "grp:alt_caps_toggle,compose:menu";
            numlock_toggle = true;
          };
          focus = {
            follows_mouse = "sloppy"; # Pointer motion focuses; keybind focus sticks
            hover_raises = false; # Hover only focuses
          };
          cursor = {
            theme = "Bibata-Modern-Ice";
            size = 24;
            follows_focus = true; # Warp the cursor to the focused window
          };
          touchpad.natural_scroll = true;
        };

        # Static workspaces, so they never get pruned or reordered.
        output =
          lib.mapAttrs (_: workspaces: {workspaces = map (workspace: workspace.name) workspaces;})
          (lib.groupBy (workspace: workspace.output) named_workspaces);

        workspace = map (ws: {
          inherit (ws) name layout;
        }) (builtins.filter (ws: ws ? layout) named_workspaces);

        general.show_cheatsheet = false;

        layout = {
          mode = "scrolling";
          gap = 2;
          scrolling.default_extent_fraction = 0.5;
        };
        appearance = {
          prefer_no_csd = true;
          border_width = 1;
          corner_radius = 8;
          blur.radius = 3;
        };

        environment = {
          # Critical for electron apps
          NIXOS_OZONE_WL = "1";
          # Wayland/GTK theming
          GDK_BACKEND = "wayland";
          QT_QPA_PLATFORM = "wayland";
          MOZ_ENABLE_WAYLAND = "1";
          GTK_USE_PORTAL = "1";
        };

        keybinds = shellBinds // appBinds // windowBinds // navigationBinds // workspaceBinds;

        window_rule =
          [
            {
              blur = true;
            }
            {
              match.layout = "stacking";
              title_bar = "on";
            }
            {
              match.app_id = "^dev.noctalia.Noctalia$";
              default_floating = true;
              default_floating_size_px = {
                width = 1020;
                height = 900;
              };
            }
            {
              match.app_id = "^dev.noctalia.UmbrielSharePicker$";
              default_floating = true;
              default_floating_size_px = {
                width = 800;
                height = 600;
              };
            }
            {
              match.app_id = "^dev.noctalia.UmbrielShortcuts$";
              default_floating = true;
              default_floating_size_px = {
                width = 940;
                height = 640;
              };
            }
            {
              match.title = "^(Picture-in-Picture|Picture in picture)$";
              default_floating = true;
              default_maximize = false;
              default_position = {
                x = 20;
                y = 20;
                anchor = "bottom_right";
              };
            }
            {
              match.title = "^notificationtoasts_.+_desktop";
              default_position = {
                x = 0;
                y = 0;
                anchor = "bottom_right";
              };
              default_focused = false;
              default_pinned = true;
            }
          ]
          ++ lib.mapAttrsToList (app_id: workspace: {
            match.app_id = app_id;
            default_workspace = workspace;
          })
          appWorkspaces
          ++ [
            {
              match.app_id = maximizedApps;
              default_maximize = true;
              default_maximize_to_edges = true;
            }
            {
              match.app_id = floatingApps;
              default_floating = true;
            }
            {
              match.app_id = "^com.elotoja.btop-popup$";
              default_floating = true;
              default_floating_size_px = {
                width = 1200;
                height = 800;
              };
            }
          ];

        layer_rule = [
          {
            match.namespace = "^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd|desktop-widget-[^\"]*)$";
            blur = true;
            blur_ignore_alpha = 0.4;
            blur_popups = true;
          }
          {
            match.namespace = "^noctalia-(notification|dock|panel|attached-panel|osd)$";
            blur_optimized = false;
          }
        ];
      };
    };
  };
}
