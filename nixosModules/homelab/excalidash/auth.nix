{
  lib,
  config,
  pkgs,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  cfg = config.modules.homelab.excalidash;
  domain = "${cfg.domainName}.${homelab.baseDomain}";
  issuer = homelab.authelia.url;
  clientId = "G0MOfC2sPXdGRQ4uIa3AOA41jhqZwb7TIzHtMUzngLgm4AUmNNFarDu10IJuVr53";
  redirectUri = "https://${domain}/api/auth/oidc/callback";
in {
  options.modules.homelab.excalidash.auth = {
    enable = lib.mkEnableOption "Enable ExcaliDash single sign-on through Authelia";
    mode = lib.mkOption {
      type = lib.types.enum ["oidc_enforced" "hybrid"];
      default = "oidc_enforced";
      description = "ExcaliDash AUTH_MODE when OIDC is enabled";
    };
  };

  config = lib.mkIf (cfg.enable && cfg.auth.enable) (lib.mkMerge [
    (outputs.lib.homelab.mkLocalOidcClient {
      inherit lib config pkgs;
      inherit (cfg) name;
      env = {
        var = "OIDC_CLIENT_SECRET";
        owner = "root";
      };
      client = {
        client_id = clientId;
        client_name = "ExcaliDash";
        claims_policy = cfg.name;
        redirect_uris = [redirectUri];
        scopes = ["openid" "profile" "email" "groups"];
      };
    })
    {
      virtualisation.oci-containers.containers."${cfg.name}-backend" = {
        environment = {
          AUTH_MODE = cfg.auth.mode;
          OIDC_PROVIDER_NAME = "Authelia";
          OIDC_ISSUER_URL = issuer;
          OIDC_CLIENT_ID = clientId;
          OIDC_REDIRECT_URI = redirectUri;
          OIDC_SCOPES = "openid profile email groups";
          OIDC_GROUPS_CLAIM = "groups";
          OIDC_ADMIN_GROUPS = homelab.authelia.adminGroup;
          OIDC_JIT_PROVISIONING = "true";
          OIDC_FIRST_USER_ADMIN = "true";
        };
        environmentFiles = [
          config.clan.core.vars.generators."${cfg.name}-oidc-env".files.env.path
        ];
      };

      # ExcaliDash checks email_verified only in the signed ID token and skips userinfo when email is present.
      services.authelia.instances.main.settings.identity_providers.oidc.claims_policies.${cfg.name}.id_token = [
        "email"
        "email_verified"
        "groups"
        "name"
        "preferred_username"
      ];
    }
  ]);
}
