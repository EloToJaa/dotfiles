{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.services.excaliself;
in {
  options.services.excaliself = {
    enable = lib.mkEnableOption "Excaliself, a self-hosted Excalidraw workspace";

    package = lib.mkPackageOption pkgs "excaliself" {};

    user = lib.mkOption {
      type = lib.types.str;
      default = "excaliself";
      description = "User account under which Excaliself runs.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "excaliself";
      description = "Group under which Excaliself runs.";
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Address on which Excaliself listens.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 3000;
      description = "Port on which Excaliself listens.";
    };

    baseUrl = lib.mkOption {
      type = lib.types.str;
      description = "Public origin URL of the Excaliself instance.";
    };

    environmentFiles = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [];
      description = "Environment files loaded into the Excaliself service.";
    };

    extraEnvironment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {};
      description = "Additional environment variables passed to Excaliself.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.excaliself = {
      description = "Excaliself";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"];
      wants = ["network-online.target"];
      environment =
        {
          BASE_URL = cfg.baseUrl;
          HOST = cfg.host;
          NODE_ENV = "production";
          PORT = toString cfg.port;
          UPDATE_CHECK = "false";
        }
        // cfg.extraEnvironment;
      serviceConfig = {
        User = cfg.user;
        Group = cfg.group;
        ExecStart = lib.getExe cfg.package;
        EnvironmentFile = cfg.environmentFiles;
        Restart = "on-failure";
        RestartSec = 5;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
      };
    };

    users.users.${cfg.user} = {
      inherit (cfg) group;
      description = "Excaliself service user";
      isSystemUser = true;
    };
    users.groups.${cfg.group} = {};
  };
}
