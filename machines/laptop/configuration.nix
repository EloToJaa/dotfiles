{config, ...}: let
  inherit (config.settings) username;
in {
  _module.args.host = "laptop";
  modules.shared = {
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
  imports = [
    ./../../nixosModules/laptop.nix
    ../../homeModules/vars.nix
    {
      home-manager.users.${username}.imports = [
        ../../homeModules/laptop.nix
      ];
    }
  ];
  clan.core.deployment.requireExplicitUpdate = true;
}
