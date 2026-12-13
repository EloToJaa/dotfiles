{config, ...}: let
  inherit (config.settings) username;
in {
  _module.args.host = "worker";
  modules.shared = {
    cpu.vendor = "intel";
    graphics = {
      vendor = "intel";
      earlyBoot = false;
      intel.legacy = true;
    };
  };
  imports = [
    ./config.nix
    ./disko.nix
    ../../homeModules/vars.nix
    {
      home-manager.users.${username}.imports = [
        ./home.nix
      ];
    }
  ];
}
