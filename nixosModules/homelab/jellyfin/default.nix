{
  lib,
  config,
  pkgs,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  cfg = config.modules.homelab.jellyfin;
  rffmpegEnabled = cfg.enable && cfg.rffmpeg.enable;
  service = outputs.lib.homelab.mkHomelabService {
    inherit lib config;
    name = "jellyfin";
    port = 8096;
    domainName = "watch";
    glance.icon = "di:jellyfin";
    gatus = {
      name = "Jellyfin";
      group = "media";
      path = "/health";
    };
    umaskUnits = lib.optionals (!rffmpegEnabled) ["jellyfin"];
  };
  jellyfinPackage =
    if rffmpegEnabled
    then
      pkgs.symlinkJoin {
        name = "jellyfin-rffmpeg-${pkgs.unstable.jellyfin.version}";
        paths = [pkgs.unstable.jellyfin];
        postBuild = ''
          rm "$out/bin/jellyfin"
          substitute "${pkgs.unstable.jellyfin}/bin/jellyfin" "$out/bin/jellyfin" \
            --replace-fail \
              "--ffmpeg=${lib.getExe' pkgs.unstable.jellyfin-ffmpeg "ffmpeg"}" \
              "--ffmpeg=${lib.getExe' pkgs.rffmpeg "ffmpeg"}"
          chmod +x "$out/bin/jellyfin"
        '';
        meta.mainProgram = "jellyfin";
      }
    else pkgs.unstable.jellyfin;
  fontsConf = pkgs.makeFontsConf {
    fontDirectories = with pkgs; [
      dejavu_fonts
      liberation_ttf
      noto-fonts
    ];
  };
in {
  options.modules.homelab.jellyfin =
    service.options
    // {
      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = false;
      };
      group = lib.mkOption {
        type = lib.types.str;
        default = homelab.groups.media;
      };
      cacheDir = lib.mkOption {
        type = lib.types.path;
        default = "/var/cache/${cfg.name}";
      };
      logDir = lib.mkOption {
        type = lib.types.path;
        default = "${homelab.logDir}${cfg.name}";
      };
    };
  imports = [
    ./auth.nix
    ./rffmpeg.nix
  ];
  config = lib.mkMerge [
    service.config
    (lib.mkIf cfg.enable {
      services.jellyfin = {
        enable = true;
        package = jellyfinPackage;
        user = cfg.name;
        inherit (cfg) group dataDir cacheDir logDir openFirewall;
      };
      systemd.tmpfiles.settings.jellyfinDirs = {
        "${cfg.dataDir}"."d".mode = lib.mkForce (
          if rffmpegEnabled
          then "2750"
          else "0750"
        );
        "${cfg.logDir}"."d".mode = lib.mkForce "0750";
      };
      systemd.services.jellyfin.environment =
        {
          FONTCONFIG_FILE = fontsConf;
          XDG_CACHE_HOME = cfg.cacheDir;
        }
        // lib.optionalAttrs (config.modules.shared.graphics.vendor == "intel") {
          LIBVA_DRIVER_NAME = "iHD";
        };
      clan.core.state.jellyfin = {
        folders = [
          cfg.dataDir
        ];
        preBackupScript = ''
          export PATH=${
            lib.makeBinPath [
              config.systemd.package
            ]
          }

          systemctl stop jellyfin.service
        '';

        postBackupScript = ''
          export PATH=${
            lib.makeBinPath [
              config.systemd.package
            ]
          }

          systemctl start jellyfin.service
        '';
      };

      users.users.${cfg.name} = {
        isSystemUser = true;
        description = cfg.name;
        inherit (cfg) group;
        extraGroups = ["video" "render"];
      };
    })
  ];
}
