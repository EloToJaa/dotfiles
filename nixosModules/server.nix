{
  lib,
  pkgs,
  ...
}: {
  networking = {
    networkmanager.enable = false;
    useDHCP = lib.mkDefault true;
  };

  hardware.facter.detected.dhcp.enable = lib.mkDefault false;

  settings.isServer = true;

  powerManagement.cpuFreqGovernor = lib.mkDefault "performance";
  imports = [
    ./default.nix
  ];

  environment = {
    variables.BROWSER = "echo";
    ldso32 = null;
    systemPackages = map lib.lowPrio [
      pkgs.curl
      pkgs.dnsutils
      pkgs.gitMinimal
      pkgs.jq
    ];
  };

  documentation = {
    enable = lib.mkDefault false;
    doc.enable = lib.mkDefault false;
    info.enable = lib.mkDefault false;
    man.enable = lib.mkDefault false;
    nixos.enable = lib.mkDefault false;
  };

  fonts.fontconfig.enable = lib.mkDefault false;
  programs.command-not-found.enable = lib.mkDefault false;

  xdg = {
    autostart.enable = lib.mkDefault false;
    icons.enable = lib.mkDefault false;
    menus.enable = lib.mkDefault false;
    mime.enable = lib.mkDefault false;
    sounds.enable = lib.mkDefault false;
  };

  services.resolved.settings.Resolve.LLMNR = lib.mkDefault "false";

  systemd = {
    enableEmergencyMode = false;
    sleep.settings.Sleep = {
      AllowSuspend = "no";
      AllowHibernation = "no";
    };
    settings.Manager = {
      RuntimeWatchdogSec = lib.mkDefault "1m";
      RebootWatchdogSec = lib.mkDefault "30s";
      KExecWatchdogSec = lib.mkDefault "1m";
    };
  };

  virtualisation.vmVariant.virtualisation.graphics = lib.mkDefault false;

  modules = {
    base = {
      enable = lib.mkDefault true;
      nix-ld.enable = lib.mkDefault true;
      smartd.enable = lib.mkDefault true;
      bootloader.enable = lib.mkDefault true;
      initrd.enable = lib.mkDefault true;
      tailscale.enable = lib.mkDefault true;
      ssh.enable = lib.mkDefault true;
      sudo.enable = lib.mkDefault true;
    };
    shared = {
      btop.enable = lib.mkDefault true;
      catppuccin.enable = lib.mkDefault true;
      containers.enable = lib.mkDefault true;
      index.enable = lib.mkDefault true;
      nfs.enable = lib.mkDefault true;
      nh.enable = lib.mkDefault true;
      graphics.enable = lib.mkDefault true;
    };
    homelab = {
      enable = lib.mkDefault true;
      groups.enable = lib.mkDefault true;
    };
  };
}
