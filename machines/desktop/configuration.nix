{config, ...}: let
  inherit (config.settings) username;
in {
  _module.args.host = "desktop";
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
    ./config.nix
    ../../homeModules/vars.nix
    {
      home-manager.users.${username}.imports = [
        ../../homeModules/desktop.nix
      ];
    }
  ];
}
