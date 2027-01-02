{config, ...}: let
  inherit (config.settings) username;
in {
  _module.args.host = "desktop";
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
