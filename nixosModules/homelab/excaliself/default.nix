{
  lib,
  config,
  pkgs,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  inherit (config.settings) timezone;
  cfg = config.modules.homelab.excaliself;
  domain = "${cfg.domainName}.${homelab.baseDomain}";
  service = outputs.lib.homelab.mkHomelabService {
    inherit lib config;
    name = "excaliself";
    port = 3013;
    description = "Enable Excaliself";
    domainName = "excali";
    dataDir = false;
    glance.icon = "di:excalidraw";
    gatus = {
      name = "Excaliself";
      group = "apps";
      path = "/api/health";
    };
  };
in {
  imports = [
    ./auth.nix
    ./service.nix
  ];

  options.modules.homelab.excaliself = service.options;

  config = lib.mkMerge [
    service.config
    (lib.mkIf cfg.enable {
      services.excaliself = {
        enable = true;
        package = pkgs.excaliself;
        user = cfg.name;
        group = cfg.name;
        inherit (cfg) port;
        baseUrl = "https://${domain}";
        environmentFiles = [
          config.clan.core.vars.generators."${cfg.name}-env".files.env.path
        ];
        extraEnvironment.TZ = timezone;
      };

      systemd.services.excaliself = {
        after = ["postgresql.service"];
        requires = ["postgresql.service"];
      };

      services.nginx.virtualHosts.${domain}.extraConfig = ''
        client_max_body_size 32M;
      '';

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
          restore.stopOnRestore = ["${cfg.name}.service"];
        };
        users.${cfg.name} = {};
      };

      clan.core.vars.generators = {
        ${cfg.name} = {
          files = {
            pgpassword.deploy = false;
            authsecret.deploy = false;
          };
          runtimeInputs = [pkgs.pwgen];
          script = ''
            pwgen -s 64 1 | tr -d '\n' > "$out/pgpassword"
            pwgen -s 64 1 | tr -d '\n' > "$out/authsecret"
          '';
        };
        "${cfg.name}-env" = {
          dependencies = [cfg.name];
          files.env.owner = cfg.name;
          script = ''
            {
              printf 'DATABASE_URL=postgresql://${cfg.name}:%s@127.0.0.1:${toString homelab.postgres.port}/${cfg.name}\n' \
                "$(cat "$in/${cfg.name}/pgpassword")"
              printf 'BETTER_AUTH_SECRET=%s\n' "$(cat "$in/${cfg.name}/authsecret")"
            } > "$out/env"
          '';
        };
      };
    })
  ];
}
