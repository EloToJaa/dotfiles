{
  pkgs,
  lib,
  config,
  inputs,
  ...
}: let
  inherit (config.settings) username ssh;
  cfg = config.modules.base.ssh;
  machine = config.clan.core.settings.machine.name;
  owner = username;
  group = username;
  clientKeys = lib.pipe cfg.clients [
    (map (client:
      inputs.clan-core.lib.getPublicValue {
        flake = inputs.self;
        machine = client;
        generator = "ssh-user";
        file = "id_mldsa44_ed25519.pub";
        default = null;
      }))
    (lib.filter (key: key != null))
    (map lib.trim)
  ];
in {
  options.modules.base.ssh = {
    enable = lib.mkEnableOption "Enable ssh";
    port = lib.mkOption {
      type = lib.types.int;
      default = 22;
      description = "ssh port";
    };
    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["desktop" "laptop" "thinker" "worker"];
      description = "Machines that get a post-quantum user SSH key authorized on every machine, plus a GitHub SSH key";
    };
    isClient = lib.mkOption {
      type = lib.types.bool;
      default = lib.elem machine cfg.clients;
      readOnly = true;
      description = "Whether this machine is one of the SSH clients";
    };
    kexAlgorithms = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "mlkem768x25519-sha256"
        "sntrup761x25519-sha512"
        "sntrup761x25519-sha512@openssh.com"
      ];
      description = "Post-quantum hybrid key exchange algorithms allowed by sshd and the user's SSH client";
    };
  };
  config = lib.mkIf (config.modules.base.enable && cfg.enable) {
    clan.core.vars.generators.ssh-user = lib.mkIf cfg.isClient {
      files = {
        id_mldsa44_ed25519 = {inherit owner group;};
        "id_mldsa44_ed25519.pub".secret = false;
        id_ed25519_github = {inherit owner group;};
        "id_ed25519_github.pub".secret = false;
      };
      runtimeInputs = [pkgs.unstable.openssh];
      # GitHub only accepts classical signature keys (see the server-sig-algs of github.com)
      script = ''
        ssh-keygen -q -t mldsa44-ed25519 -N "" -C "${username}@${machine}" -f "$out/id_mldsa44_ed25519"
        ssh-keygen -q -t ed25519 -N "" -C "${username}@${machine}-github" -f "$out/id_ed25519_github"
      '';
    };

    programs.ssh.knownHosts."github.com".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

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

    programs.ssh.package = pkgs.unstable.openssh;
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
        KexAlgorithms = cfg.kexAlgorithms;
      };
    };
    users.users.${username}.openssh.authorizedKeys.keys = [ssh.keys.user] ++ clientKeys;
    networking.firewall.allowedTCPPorts = [
      cfg.port
    ];
  };
}
