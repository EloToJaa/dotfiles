{
  lib,
  config,
  inputs,
  ...
}: let
  vms = config.modules.vms;
  cfg = vms.win11;
  nixvirtLib = inputs.nixvirt.lib;
  pool_path = "${vms.storageDir}/win11";
in {
  options.modules.vms.win11 = {
    enable = lib.mkEnableOption "Windows 11 VM";
  };

  config = lib.mkIf (vms.enable && cfg.enable) {
    systemd.tmpfiles.rules = ["d ${pool_path} 0755 root root -"];

    virtualisation.libvirt = {
      swtpm.enable = true;
      connections."qemu:///system" = {
        pools = [
          {
            definition = nixvirtLib.pool.writeXML {
              name = "win11";
              uuid = "8f9638ff-dd60-4647-b231-f2e412822f05";
              type = "dir";
              target.path = pool_path;
            };
            active = true;
            volumes = [
              {
                definition = nixvirtLib.volume.writeXML {
                  name = "win11.qcow2";
                  capacity = {
                    count = 100;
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
            definition = nixvirtLib.domain.writeXML (nixvirtLib.domain.templates.windows {
              name = "win11";
              uuid = "53303970-b084-43ec-a79a-3a29e7ab30ad";
              vcpu.count = 4;
              memory = {
                count = 8;
                unit = "GiB";
              };
              storage_vol = {
                pool = "win11";
                volume = "win11.qcow2";
              };
              nvram_path = "${pool_path}/win11.nvram";
              virtio_net = true;
              virtio_drive = true;
              virtio_video = false;
              install_virtio = true;
            });
          }
        ];
      };
    };
  };
}
