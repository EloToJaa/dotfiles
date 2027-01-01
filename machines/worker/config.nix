{
  imports = [../../nixosModules/server.nix];

  modules.homelab = {
    alloy.enable = true;
    harmonia.enable = true;
    jellyfin.rffmpeg.runner.enable = true;
    nixbot.enable = true;
    postgres.enable = true;
    t3-code.enable = true;
    nginx.enable = true;
  };

  modules.shared.nfs = {
    enable = true;
    shares = ["Media"];
  };

  services = {
    nixbot = {
      # Explicit evalWorkerCount is required so Nixbot honors evalMaxMemorySize
      # instead of clamping auto-sized workers to its 2048 MiB default.
      evalWorkerCount = 3;
      evalMaxMemorySize = 4 * 1024;
      buildConcurrency = 2;
    };
    thermald.enable = true;
  };

  # With intel_pstate HWP active, powersave still boosts under load while
  # letting this NUC cool down between builds instead of idling at 4 GHz.
  powerManagement.cpuFreqGovernor = "powersave";

  nix.settings = {
    max-jobs = 2;
    cores = 4;
  };

  systemd.services = {
    nix-daemon.serviceConfig = {
      MemoryHigh = "16G";
      MemoryMax = "20G";
    };
    tailscaled.serviceConfig.OOMScoreAdjust = -900;
    sshd.serviceConfig.OOMScoreAdjust = -900;
    alloy.serviceConfig.MemoryMin = "256M";
  };

  swapDevices = [
    {
      device = "/swapfile";
      size = 8 * 1024;
    }
  ];
}
