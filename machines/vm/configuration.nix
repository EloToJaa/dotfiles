{
  lib,
  config,
  ...
}: let
  inherit (config.settings) username;
in {
  imports = [
    ./disko.nix
    ../../nixosModules/desktop.nix
    ../../nixosModules/vm.nix
    ../../homeModules/vars.nix
    {
      home-manager.users.${username}.imports = [
        ../../homeModules/desktop.nix
      ];
    }
  ];

  _module.args.host = "vm";
  networking.hostName = "vm";
  nixpkgs.hostPlatform = "x86_64-linux";
  boot.loader.grub.devices = lib.mkForce [config.disko.devices.disk.main.device];

  services.spice-vdagentd.enable = true;

  modules = {
    core = {
      bluetooth.enable = false;
      camera.enable = false;
      mullvad.enable = false;
      virtualization.enable = false;
    };
    gaming.enable = false;
  };
}
