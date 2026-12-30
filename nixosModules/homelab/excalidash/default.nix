{
  lib,
  config,
  pkgs,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  inherit (config.settings) timezone;
  cfg = config.modules.homelab.excalidash;
  domain = "${cfg.domainName}.${homelab.baseDomain}";
  service = outputs.lib.homelab.mkHomelabService {
    inherit lib config;
    name = "excalidash";
    port = 3013;
    description = "Enable ExcaliDash";
    domainName = "excali";
    dataDir = false;
    glance.icon = "di:excalidraw";
    gatus = {
      name = "ExcaliDash";
      group = "apps";
      path = "/api/health";
    };
  };
in {
  imports = [
    ./auth.nix
  ];

  options.modules.homelab.excalidash =
    service.options
    // {
      backendPort = lib.mkOption {
        type = lib.types.port;
        default = 3014;
        description = "Loopback port for the ExcaliDash backend service";
      };
      backendImage = lib.mkOption {
        type = lib.types.str;
        default = "zimengxiong/excalidash-backend:0.8.0";
        description = "OCI image for the ExcaliDash backend";
      };
      frontendImage = lib.mkOption {
        type = lib.types.str;
        default = "zimengxiong/excalidash-frontend:0.8.0";
        description = "OCI image for the ExcaliDash frontend";
      };
    };

  config = lib.mkMerge [
    service.config
    (lib.mkIf cfg.enable {
      virtualisation.oci-containers.containers = {
        "${cfg.name}-backend" = {
          image = cfg.backendImage;
          serviceName = "${cfg.name}-backend";
          extraOptions = ["--network=host"];
          environment = {
            DATABASE_PROVIDER = "postgresql";
            BACKEND_HOST = "127.0.0.1";
            PORT = toString cfg.backendPort;
            NODE_ENV = "production";
            FRONTEND_URL = "https://${domain}";
            TRUST_PROXY = "1";
            AUTH_MODE = lib.mkDefault "local";
            UPDATE_CHECK_OUTBOUND = "false";
            TZ = timezone;
          };
          environmentFiles = [
            config.clan.core.vars.generators."${cfg.name}-env".files.env.path
          ];
        };

        "${cfg.name}-frontend" = {
          image = cfg.frontendImage;
          serviceName = "${cfg.name}-frontend";
          dependsOn = ["${cfg.name}-backend"];
          ports = ["127.0.0.1:${toString cfg.port}:8080"];
          # Host nginx proxies /api/ and /socket.io/ directly to the backend.
          # A literal IP avoids DNS resolution in `nginx -t` while Podman DNS is disabled for Blocky.
          environment = {
            BACKEND_URL = "127.0.0.1:8000";
            TZ = timezone;
          };
        };
      };

      systemd.services."${cfg.name}-backend" = {
        after = ["postgresql.service"];
        requires = ["postgresql.service"];
      };

      services.nginx.virtualHosts.${domain} = {
        extraConfig = ''
          client_max_body_size 128M;
        '';
        locations = {
          "/".extraConfig = ''
            proxy_hide_header X-Frame-Options;
            proxy_hide_header X-Content-Type-Options;
            proxy_hide_header Referrer-Policy;
          '';
          "/api/" = {
            proxyPass = "http://127.0.0.1:${toString cfg.backendPort}/";
            proxyWebsockets = true;
            extraConfig = ''
              proxy_connect_timeout 300s;
              proxy_send_timeout 300s;
              proxy_read_timeout 300s;
            '';
          };
          "/socket.io/" = {
            proxyPass = "http://127.0.0.1:${toString cfg.backendPort}/socket.io/";
            proxyWebsockets = true;
            extraConfig = ''
              proxy_read_timeout 3600s;
              proxy_send_timeout 3600s;
            '';
          };
        };
      };

      clan.core.postgresql = {
        databases.${cfg.name} = {
          create = {
            enable = true;
            options = {
              LC_COLLATE = "C";
              LC_CTYPE = "C";
              ENCODING = "UTF8";
              OWNER = cfg.name;
              TEMPLATE = "template0";
            };
          };
          restore.stopOnRestore = ["${cfg.name}-backend.service"];
        };
        users.${cfg.name} = {};
      };

      clan.core.vars.generators = {
        ${cfg.name} = {
          files = {
            pgpassword.deploy = false;
            jwtsecret.deploy = false;
            csrfsecret.deploy = false;
          };
          runtimeInputs = [pkgs.pwgen];
          script = ''
            pwgen -s 64 1 | tr -d '\n' > "$out/pgpassword"
            pwgen -s 64 1 | tr -d '\n' > "$out/jwtsecret"
            pwgen -s 64 1 | tr -d '\n' > "$out/csrfsecret"
          '';
        };
        "${cfg.name}-env" = {
          dependencies = [cfg.name];
          files.env = {};
          script = ''
            {
              printf 'DATABASE_URL=postgresql://${cfg.name}:%s@127.0.0.1:${toString homelab.postgres.port}/${cfg.name}\n' \
                "$(cat "$in/${cfg.name}/pgpassword")"
              printf 'JWT_SECRET=%s\n' "$(cat "$in/${cfg.name}/jwtsecret")"
              printf 'CSRF_SECRET=%s\n' "$(cat "$in/${cfg.name}/csrfsecret")"
            } > "$out/env"
          '';
        };
      };
    })
  ];
}
