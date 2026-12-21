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
    ./arch.nix
    ./nixos.nix
    ./win11.nix
  ];

  options.modules.vms = {
    enable = lib.mkEnableOption "declarative virtual machines";
    storageDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/data/vms";
      description = "Base directory for VM storage pools";
    };
    isoDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/data/iso";
      description = "Directory for ISO images";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = ["d ${cfg.isoDir} 0755 - - -"];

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
        pools = [
          {
            definition = nixvirtLib.pool.writeXML {
              name = "iso";
              uuid = "26897d83-dcae-4525-82b6-8ece9f9d60d1";
              type = "dir";
              target.path = cfg.isoDir;
            };
            active = true;
          }
        ];
        domains = [];
      };
    };
  };
}
