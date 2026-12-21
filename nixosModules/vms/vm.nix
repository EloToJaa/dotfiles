{
  lib,
  config,
  inputs,
  ...
}: let
  vms = config.modules.vms;
  cfg = vms.vm;
  nixvirtLib = inputs.nixvirt.lib;
  pool_path = "${vms.storageDir}/vm";
in {
  options.modules.vms.vm = {
    enable = lib.mkEnableOption "NixOS desktop VM";
  };

  config = lib.mkIf (vms.enable && cfg.enable) {
    systemd.tmpfiles.rules = ["d ${pool_path} 0755 root root -"];

    virtualisation.libvirt.connections."qemu:///system" = {
      pools = [
        {
          definition = nixvirtLib.pool.writeXML {
            name = "vm";
            uuid = "6b7a7929-45d4-41cb-ae75-fa2d83f23018";
            type = "dir";
            target.path = pool_path;
          };
          active = true;
          volumes = [
            {
              definition = nixvirtLib.volume.writeXML {
                name = "vm.qcow2";
                capacity = {
                  count = 64;
                  unit = "GiB";
                };
                target.format.type = "qcow2";
              };
            }
          ];
        }
      ];
      domains = [
        {
          definition = nixvirtLib.domain.writeXML (nixvirtLib.domain.templates.linux {
            name = "vm";
            uuid = "833e2c68-59b8-4078-9a6e-6f00959c9b6d";
            vcpu.count = 4;
            memory = {
              count = 8;
              unit = "GiB";
            };
            storage_vol = {
              pool = "vm";
              volume = "vm.qcow2";
            };
          });
        }
      ];
    };
  };
}
