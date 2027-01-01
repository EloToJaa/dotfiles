{
  config,
  lib,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  cfg = homelab.trawl;
  ns = config.services.wireguard-netns.namespace;
  service = outputs.lib.homelab.mkHomelabService {
    inherit lib config;
    name = "trawl";
    port = 8191;
    glance = {
      title = "Trawl";
      group = "media";
      icon = "mdi:spider-web";
    };
    gatus = {
      name = "Trawl";
      group = "media";
      path = "/health";
      conditions = [
        "[STATUS] == 200"
        "[BODY].status == ok"
      ];
    };
    forwardAuth = {};
  };
in {
  options.modules.homelab.trawl =
    service.options
    // {
      image = lib.mkOption {
        type = lib.types.str;
        default = "ghcr.io/germondai/trawl:latest";
        description = "OCI image for Trawl";
      };
      browserPoolSize = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = "Number of concurrent browser instances in the pool";
      };
      shmSize = lib.mkOption {
        type = lib.types.str;
        default = "1g";
        description = "Size of /dev/shm for the browser container";
      };
      wireguard.enable = lib.mkOption {
        type = lib.types.bool;
        default = config.services.wireguard-netns.enable;
        defaultText = lib.literalExpression "config.services.wireguard-netns.enable";
        description = "Run Trawl inside the WireGuard network namespace so it shares the VPN exit IP with Prowlarr";
      };
      metricsDashboard.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Trawl's built-in metrics dashboard at /dashboard";
      };
      mcp.enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Trawl's Streamable HTTP MCP endpoint at /mcp";
      };
      extraEnvironment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        description = "Additional environment variables passed to the Trawl container";
      };
    };

  config = lib.mkMerge [
    service.config
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = !(homelab.prowlarr.flaresolverr.enable && cfg.port == homelab.prowlarr.flaresolverr.port);
          message = "modules.homelab.trawl and modules.homelab.prowlarr.flaresolverr cannot share port ${toString cfg.port}";
        }
        {
          assertion = !cfg.wireguard.enable || config.services.wireguard-netns.enable;
          message = "modules.homelab.trawl.wireguard.enable requires services.wireguard-netns.enable";
        }
      ];

      modules.homelab.prometheus.scrapeTargets = [
        {
          job_name = cfg.name;
          address = "127.0.0.1:${toString cfg.port}";
        }
      ];

      services.nginx.virtualHosts."${cfg.domainName}.${homelab.baseDomain}".locations."= /metrics".return = "404";

      virtualisation.oci-containers.containers.${cfg.name} = {
        inherit (cfg) image;
        serviceName = cfg.name;
        ports = lib.optional (!cfg.wireguard.enable) "127.0.0.1:${toString cfg.port}:8191";
        environment =
          {
            SESSION_CACHE_DRIVER = "memory";
            BROWSER_POOL_SIZE = toString cfg.browserPoolSize;
            MCP_ENABLED = lib.boolToString cfg.mcp.enable;
            METRICS_DASHBOARD_ENABLED = lib.boolToString cfg.metricsDashboard.enable;
            METRICS_DB_PATH = "/data/metrics/trawl.sqlite";
          }
          // lib.optionalAttrs cfg.wireguard.enable {
            HOST = "127.0.0.1";
            PORT = toString cfg.port;
          }
          // cfg.extraEnvironment;
        volumes = lib.optional cfg.metricsDashboard.enable "${cfg.dataDir}/metrics:/data/metrics";
        extraOptions =
          [
            "--shm-size=${cfg.shmSize}"
          ]
          ++ lib.optional cfg.wireguard.enable "--network=host"
          ++ lib.optional (!cfg.wireguard.enable && homelab.blocky.enable) "--dns=10.88.0.1";
      };

      systemd.tmpfiles.rules = lib.optionals cfg.metricsDashboard.enable [
        "d ${cfg.dataDir} 750 root root - -"
        "d ${cfg.dataDir}/metrics 750 root root - -"
      ];

      systemd.services.${cfg.name} = lib.mkIf cfg.wireguard.enable {
        bindsTo = ["netns@${ns}.service"];
        requires = [
          "network-online.target"
          "${ns}.service"
        ];
        after = [
          "netns@${ns}.service"
          "${ns}.service"
          "network-online.target"
        ];
        serviceConfig.NetworkNamespacePath = ["/var/run/netns/${ns}"];
      };

      systemd.services."${cfg.name}-proxy" = lib.mkIf cfg.wireguard.enable {
        description = "Proxy to ${cfg.name} in Network Namespace";
        requires = ["${cfg.name}-proxy.socket"];
        after = [
          "${cfg.name}.service"
          "${cfg.name}-proxy.socket"
        ];
        unitConfig = {
          JoinsNamespaceOf = "${cfg.name}.service";
          Requisite = "${cfg.name}.service";
        };
        serviceConfig = {
          DynamicUser = true;
          ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd --exit-idle-time=5min 127.0.0.1:${toString cfg.port}";
          PrivateNetwork = "yes";
        };
      };

      systemd.sockets."${cfg.name}-proxy" = lib.mkIf cfg.wireguard.enable {
        description = "Socket for Proxy to ${cfg.name}";
        listenStreams = ["127.0.0.1:${toString cfg.port}"];
        wantedBy = ["sockets.target"];
      };

      clan.core.state.trawl = lib.mkIf cfg.metricsDashboard.enable {
        folders = [cfg.dataDir];
        preBackupScript = ''
          export PATH=${lib.makeBinPath [config.systemd.package]}

          ${lib.optionalString cfg.wireguard.enable ''
            systemctl stop ${cfg.name}-proxy.socket
            systemctl stop ${cfg.name}-proxy.service
          ''}
          systemctl stop ${cfg.name}.service
        '';
        postBackupScript = ''
          export PATH=${lib.makeBinPath [config.systemd.package]}

          systemctl start ${cfg.name}.service
          ${lib.optionalString cfg.wireguard.enable ''
            systemctl start ${cfg.name}-proxy.socket
          ''}
        '';
      };
    })
  ];
}
