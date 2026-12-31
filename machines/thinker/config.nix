{config, ...}: let
  inherit (config.settings) username;
in {
  imports = [../../nixosModules/laptop.nix];

  home-manager.users.${username}.modules.ai = {
    computer-use.enable = true;
    virtual-display = {
      enable = true;
      vnc.enable = true;
    };
  };
}
