{
  config,
  inputs,
  ...
}: let
  inherit (config.settings) username;
in {
  imports = [
    inputs.craftapps.nixosModules.default
    ../../nixosModules/desktop.nix
  ];

  modules = {
    shared = {
      btrfs = {
        scrub.enable = true;
        snapshots = {
          enable = true;
          subvolumes.home = "/home";
        };
      };
      cpu.vendor = "amd";
      graphics.vendor = "amd";
    };
    vms = {
      enable = true;
      arch.enable = true;
      nixos.enable = true;
      win11.enable = true;
    };
  };

  programs.craftapps.enable = true; # links /usr/share/fonts for the artcraft apps' text tools

  home-manager.users.${username}.modules.gaming = {
    pengvin.enable = true;
    vicelauncher.enable = true;
  };
}
