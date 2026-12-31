{
  host,
  pkgs,
  lib,
  config,
  inputs,
  ...
}: let
  inherit (config.settings) dns username;
  cfg = config.modules.base;
  interfaceName = "tailscale0";
in {
  options.modules.base.tailscale = {
    enable = lib.mkEnableOption "Enable tailscale";
  };
  config = lib.mkIf cfg.enable {
    clan.core.vars.generators.tailscale = lib.mkIf cfg.tailscale.enable {
      prompts.auth-key = {
        description = "Tailscale auth key";
        type = "hidden";
      };
      files.auth-key = {
        secret = true;
      };
      share = true;
      script = ''
        cat $prompts/auth-key > $out/auth-key
      '';
    };
    environment.systemPackages = [
      # Clan otherwise chooses Zenity whenever a graphical session is present,
      # even in a terminal. Prefer dialog for terminal input, retaining the GUI fallback.
      ((inputs.clan-core.packages.${pkgs.stdenv.hostPlatform.system}.clan-cli.override {
          # clan-core pins nix_2_31, which nixpkgs has removed.
          nix = pkgs.unstable.nixVersions.nix_2_34;
        }).overrideAttrs (old: {
          # nixpkgs no longer word-splits makeWrapperArgs, so clan-core's "--unset VAR"
          # entries must be split into separate arguments.
          makeWrapperArgs =
            lib.concatMap (
              arg:
                if lib.hasPrefix "--unset " arg
                then lib.splitString " " arg
                else [arg]
            )
            old.makeWrapperArgs;
          postPatch =
            (old.postPatch or "")
            + ''
              # Prefer terminal askpass when Clan is launched interactively.
              substituteInPlace clan_lib/ssh/remote.py \
                --replace-fail \
                  'elif os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"):' \
                  'elif not sys.stdin.isatty() and (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):'
            '';
        }))
    ];
    networking = {
      hostName = host;
      networkmanager = {
        enable = lib.mkDefault true;
        dns = "systemd-resolved";
        settings.connectivity.uri = "http://nmcheck.gnome.org/check_network_status.txt";
      };
      firewall = {
        enable = lib.mkDefault true;
        logRefusedConnections = lib.mkDefault false;
      };
      nameservers = dns;
    };
    services.resolved = {
      enable = true;
      settings.Resolve = {
        DNSSEC = "false";
        Domains = ["~."];
        FallbackDNS = dns;
        DNSOverTLS = "opportunistic";
      };
    };
    networking.firewall.trustedInterfaces = lib.mkIf cfg.tailscale.enable [interfaceName];
    services.tailscale = lib.mkIf cfg.tailscale.enable {
      enable = true;
      inherit interfaceName;
      package = pkgs.unstable.tailscale;
      # Enable caddy to acquire certificates from the tailscale daemon
      # - https://tailscale.com/blog/caddy
      permitCertUid = lib.mkIf config.services.nginx.enable "nginx";
      openFirewall = true;
      useRoutingFeatures = "both";
      authKeyFile = config.clan.core.vars.generators.tailscale.files.auth-key.path;
      extraSetFlags = ["--operator=${username}"];
    };
    users.users.${username}.extraGroups = lib.mkIf config.networking.networkmanager.enable [
      "networkmanager"
    ];

    systemd = {
      network = {
        wait-online.enable = false;
        networks = lib.mkIf (!config.networking.useDHCP) {
          "99-ethernet-default-dhcp".enable = false;
          "99-wireless-client-dhcp".enable = false;
        };
      };
      services = {
        # Workaround https://github.com/NixOS/nixpkgs/issues/180175
        NetworkManager-wait-online.enable = lib.mkIf config.networking.networkmanager.enable false;
        systemd-networkd.stopIfChanged = false;
        systemd-resolved.stopIfChanged = false;
      };
    };
  };
}
