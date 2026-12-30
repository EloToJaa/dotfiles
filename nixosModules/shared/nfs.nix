{
  host,
  config,
  lib,
  ...
}: let
  inherit (config.settings) nfs;
  hostname =
    if (host == "desktop" || host == "server" || host == "worker")
    then nfs.local
    else nfs.remote;
  options = [
    "x-systemd.automount"
    "noauto"
    "nofail"
    "x-systemd.after=network-online.target"
    "x-systemd.mount-timeout=10"
    "x-systemd.idle-timeout=5min"
    "soft"
    "softreval"
    "timeo=50"
    "retrans=3"
  ];
  fsType = "nfs";
  cfg = config.modules.shared.nfs;
in {
  options.modules.shared.nfs = {
    enable = lib.mkEnableOption "Enable nfs";
    shares = lib.mkOption {
      type = lib.types.listOf (lib.types.enum ["Data" "Backups" "Media"]);
      default = ["Data" "Backups" "Media"];
      description = "TrueNAS NFS shares to mount under /mnt.";
    };
  };
  config = lib.mkIf cfg.enable {
    fileSystems = lib.listToAttrs (map (share: {
        name = "/mnt/${share}";
        value = {
          device = "${hostname}:/mnt/Main/Secure/${share}";
          inherit fsType options;
        };
      })
      cfg.shares);
  };
}
