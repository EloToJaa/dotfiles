{inputs, ...}: let
  inherit (inputs.nixvirt) lib;
  pool_path = "/mnt/data/vms/vm";
in {
  imports = [inputs.nixvirt.nixosModules.default];

  systemd.tmpfiles.rules = ["d ${pool_path} 0755 root root -"];

  virtualisation.libvirt = {
    enable = true;
    connections."qemu:///system" = {
      networks = [
        {
          definition = lib.network.writeXML (lib.network.templates.bridge {
            uuid = "0fc50787-76f2-406c-841d-768199da1d76";
            subnet_byte = 122;
          });
          active = true;
        }
      ];
      pools = [
        {
          definition = lib.pool.writeXML {
            name = "vm";
            uuid = "6b7a7929-45d4-41cb-ae75-fa2d83f23018";
            type = "dir";
            target.path = pool_path;
          };
          active = true;
          volumes = [
            {
              definition = lib.volume.writeXML {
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
          definition = lib.domain.writeXML (lib.domain.templates.linux {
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
