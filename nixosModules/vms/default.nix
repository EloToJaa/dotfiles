{
  lib,
  config,
  inputs,
  ...
}: let
  cfg = config.modules.vms;
  nixvirtLib = inputs.nixvirt.lib;
in {
  imports = [
    inputs.nixvirt.nixosModules.default
    ./vm.nix
  ];

  options.modules.vms = {
    enable = lib.mkEnableOption "declarative virtual machines";
    storageDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/data/vms";
      description = "Base directory for VM storage pools";
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.libvirt = {
      enable = true;
      connections."qemu:///system" = {
        networks = [
          {
            definition = nixvirtLib.network.writeXML (nixvirtLib.network.templates.bridge {
              uuid = "0fc50787-76f2-406c-841d-768199da1d76";
              subnet_byte = 122;
            });
            active = true;
          }
        ];
        pools = [];
        domains = [];
      };
    };
  };
}
