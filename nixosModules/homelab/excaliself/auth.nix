{
  lib,
  config,
  pkgs,
  outputs,
  ...
}: let
  inherit (config.modules) homelab;
  cfg = config.modules.homelab.excaliself;
  domain = "${cfg.domainName}.${homelab.baseDomain}";
  issuer = homelab.authelia.url;
  clientId = "G0MOfC2sPXdGRQ4uIa3AOA41jhqZwb7TIzHtMUzngLgm4AUmNNFarDu10IJuVr53";
in {
  options.modules.homelab.excaliself.auth = {
    enable = lib.mkEnableOption "Enable Excaliself single sign-on through Authelia";
    ssoOnly = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Disable email/password sign-in and require Authelia SSO";
    };
    allowedDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Email domains allowed to self-provision accounts on first SSO sign-in";
    };
  };

  config = lib.mkIf (cfg.enable && cfg.auth.enable) (lib.mkMerge [
    (outputs.lib.homelab.mkLocalOidcClient {
      inherit lib config pkgs;
      inherit (cfg) name;
      env = {
        var = "OIDC_CLIENT_SECRET";
        owner = cfg.name;
      };
      client = {
        client_id = clientId;
        client_name = "Excaliself";
        redirect_uris = ["https://${domain}/api/auth/callback/oidc"];
        # Better Auth's genericOAuth sends client credentials in the token request body by default.
        token_endpoint_auth_method = "client_secret_post";
      };
    })
    {
      services.excaliself = {
        environmentFiles = [
          config.clan.core.vars.generators."${cfg.name}-oidc-env".files.env.path
        ];
        extraEnvironment =
          {
            OIDC_ISSUER = issuer;
            OIDC_CLIENT_ID = clientId;
            OIDC_NAME = "Authelia";
            SSO_ONLY = lib.boolToString cfg.auth.ssoOnly;
          }
          // lib.optionalAttrs (cfg.auth.allowedDomains != []) {
            SSO_ALLOWED_DOMAINS = lib.concatStringsSep "," cfg.auth.allowedDomains;
          };
      };
    }
  ]);
}
