{
  lib,
  config,
  inputs,
  ...
}: let
  vms = config.modules.vms;
  cfg = vms.arch;
  nixvirtLib = inputs.nixvirt.lib;
  pool_path = "${vms.storageDir}/arch";
in {
  options.modules.vms.arch = {
    enable = lib.mkEnableOption "Arch Linux VM";
  };

  config = lib.mkIf (vms.enable && cfg.enable) {
    systemd.tmpfiles.rules = ["d ${pool_path} 0755 root root -"];

    virtualisation.libvirt.connections."qemu:///system" = {
      pools = [
        {
          definition = nixvirtLib.pool.writeXML {
            name = "arch";
            uuid = "01d4c561-c268-4c34-9ba5-26e092330ecc";
            type = "dir";
            target.path = pool_path;
          };
          active = true;
          volumes = [
            {
              definition = nixvirtLib.volume.writeXML {
                name = "arch.qcow2";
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
            name = "arch";
            uuid = "ea1696d0-54b4-48c0-bfd9-6ab3b597d419";
            vcpu.count = 4;
            memory = {
              count = 8;
              unit = "GiB";
            };
            storage_vol = {
              pool = "arch";
              volume = "arch.qcow2";
            };
          });
        }
      ];
    };
  };
}
