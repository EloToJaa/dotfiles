{
  pkgs,
  lib,
  config,
  ...
}: let
  inherit (config.settings) username ssh;
  cfg = config.modules.base.ssh;
in {
  options.modules.base.ssh = {
    enable = lib.mkEnableOption "Enable ssh";
    port = lib.mkOption {
      type = lib.types.int;
      default = 22;
      description = "ssh port";
    };
  };
  config = lib.mkIf (config.modules.base.enable && cfg.enable) {
    # SSH Certificate Authority (shared)
    # clan.core.vars.generators.ssh-ca = {
    #   share = true;
    #   files = {
    #     "ca" = {
    #       secret = true;
    #       deploy = false;
    #     };
    #     "ca.pub".secret = false;
    #   };
    #
    #   runtimeInputs = [pkgs.openssh];
    #   script = ''
    #     ssh-keygen -t ed25519 -N "" -f $out/ca
    #   '';
    # };

    # Host-specific SSH keys
    # clan.core.vars.generators.ssh-host = {
    #   files = {
    #     "ssh_host_ed25519_key" = {
    #       secret = true;
    #       owner = "root";
    #       group = "root";
    #       mode = "0600";
    #     };
    #     "ssh_host_ed25519_key.pub".secret = false;
    #     "ssh_host_ed25519_key-cert.pub".secret = false;
    #   };
    #
    #   dependencies = ["ssh-ca"];
    #   runtimeInputs = [pkgs.openssh];
    #   script = ''
    #     # Generate host key
    #     ssh-keygen -t ed25519 -N "" -f $out/ssh_host_ed25519_key
    #
    #     # Sign with CA
    #     ssh-keygen -s $in/ssh-ca/ca \
    #       -I "host:${config.networking.hostName}" \
    #       -h \
    #       -V -5m:+365d \
    #       $out/ssh_host_ed25519_key.pub
    #   '';
    # };

    programs.ssh = {
      package = pkgs.unstable.openssh;
      knownHosts = {
        "github.com".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
        "gitlab.com".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
        "git.sr.ht".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMZvRd4EtM7R+IHVMWmDkVU3VLQTSwQDSAvW0t2Tkj60";
      };
    };
    services.openssh = {
      enable = true;
      ports = [cfg.port];
      # Configure SSH to use the generated keys
      # hostKeys = [
      #   {
      #     path = config.clan.core.vars.generators.ssh-host.files."ssh_host_ed25519_key".path;
      #     type = "ed25519";
      #   }
      # ];
      settings = {
        PasswordAuthentication = false;
        AllowUsers = null;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        StreamLocalBindUnlink = true;
        UseDns = false;
        X11Forwarding = false;
      };
      authorizedKeysFiles = lib.mkIf (!config.services.forgejo.enable) (lib.mkForce ["/etc/ssh/authorized_keys.d/%u"]);
    };
    users.users.${username}.openssh.authorizedKeys.keys = [
      ssh.keys.user
    ];
    networking.firewall.allowedTCPPorts = [
      cfg.port
    ];
  };
}
