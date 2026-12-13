{
  lib,
  config,
  pkgs,
  ...
}: let
  cfg = config.modules.shared.graphics;
in {
  config = lib.mkIf (cfg.enable && cfg.vendor == "intel") {
    services.xserver.videoDrivers = ["modesetting"];
    boot.initrd.kernelModules = lib.mkIf cfg.earlyBoot ["i915"];
    hardware.graphics.extraPackages = with pkgs;
      [intel-media-driver]
      ++ (
        if cfg.intel.legacy
        then [intel-compute-runtime-legacy1]
        else [vpl-gpu-rt intel-compute-runtime]
      );
    environment.sessionVariables.LIBVA_DRIVER_NAME = lib.mkDefault "iHD";
  };
}
