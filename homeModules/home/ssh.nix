{
  lib,
  osConfig,
  ...
}: let
  inherit (osConfig.modules.base) ssh;
  keys = osConfig.clan.core.vars.generators.ssh-user.files or null;
in {
  config = lib.mkIf (keys != null) {
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings = {
        "github.com" = {
          User = "git";
          IdentityFile = keys.id_ed25519_github.path;
          IdentitiesOnly = true;
          KexAlgorithms = lib.concatStringsSep "," ssh.kexAlgorithms;
        };
        "*" = {
          IdentityFile = [
            keys.id_mldsa44_ed25519.path
            "~/.ssh/id_ed25519"
          ];
          ForwardAgent = false;
          HashKnownHosts = false;
          UserKnownHostsFile = "~/.ssh/known_hosts";
        };
      };
    };
  };
}
