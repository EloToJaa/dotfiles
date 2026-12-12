{
  config,
  lib,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  inherit (config.settings) timezone;
  cfg = config.modules.homelab.fileflows;
  service = outputs.lib.homelab.mkHomelabService {
    inherit lib config;
    name = "fileflows";
    port = 19200;
    glance.icon = "di:fileflows";
    gatus = {
      name = "FileFlows";
      group = "media";
      # FileFlows' built-in liveness endpoint (returns "I'm listening").
      path = "/frasier";
    };
    forwardAuth = {};
  };
in {
  options.modules.homelab.fileflows =
    service.options
    // {
      image = lib.mkOption {
        type = lib.types.str;
        default = "revenz/fileflows:latest";
        description = "OCI image for FileFlows";
      };
      group = lib.mkOption {
        type = lib.types.str;
        default = homelab.groups.media;
      };
      uid = lib.mkOption {
        type = lib.types.int;
        default = 379;
      };
      logDir = lib.mkOption {
        type = lib.types.path;
        default = "${homelab.logDir}${cfg.name}";
      };
      tempDir = lib.mkOption {
        type = lib.types.path;
        default = "/var/cache/${cfg.name}";
        description = "Local scratch directory for active file processing";
      };
      mediaDir = lib.mkOption {
        type = lib.types.path;
        default = "/mnt/Media";
      };
    };

  config = lib.mkMerge [
    service.config
    (lib.mkIf cfg.enable {
      virtualisation.oci-containers.containers.${cfg.name} = {
        inherit (cfg) image;
        serviceName = cfg.name;
        ports = ["127.0.0.1:${toString cfg.port}:5000"];
        environment = {
          PGID = toString config.users.groups.${cfg.group}.gid;
          PUID = toString cfg.uid;
          TZ = timezone;
        };
        volumes = [
          "${cfg.dataDir}/Data:/app/Data"
          "${cfg.dataDir}/common:/app/common"
          "${cfg.logDir}:/app/Logs"
          "${cfg.tempDir}:/temp"
          "${cfg.mediaDir}:${cfg.mediaDir}:rslave"
        ];
        extraOptions =
          lib.optional config.modules.homelab.blocky.enable "--dns=10.88.0.1"
          ++ lib.optionals config.modules.shared.graphics.enable [
            "--device=/dev/dri:/dev/dri"
            "--group-add=${toString config.ids.gids.render}"
          ];
      };

      systemd.services.${cfg.name} = {
        unitConfig.RequiresMountsFor = [cfg.mediaDir];
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.dataDir} 750 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.dataDir}/Data 750 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.dataDir}/common 750 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.logDir} 750 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.tempDir} 750 ${cfg.name} ${cfg.group} - -"
      ];

      clan.core.state.fileflows = {
        folders = [
          cfg.dataDir
        ];
        preBackupScript = ''
          export PATH=${
            lib.makeBinPath [
              config.systemd.package
            ]
          }

          systemctl stop ${cfg.name}.service
        '';
        postBackupScript = ''
          export PATH=${
            lib.makeBinPath [
              config.systemd.package
            ]
          }

          systemctl start ${cfg.name}.service
        '';
      };

      users.users.${cfg.name} = {
        inherit (cfg) uid group;
        isSystemUser = true;
        description = cfg.name;
        extraGroups = lib.optionals config.modules.shared.graphics.enable [
          "render"
          "video"
        ];
      };
    })
  ];
}
