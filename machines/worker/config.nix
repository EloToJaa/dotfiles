{pkgs, ...}: {
  imports = [../../nixosModules/server.nix];

  modules.homelab = {
    alloy.enable = true;
    harmonia.enable = true;
    jellyfin.rffmpeg.runner.enable = true;
    nixbot.enable = true;
    t3-code.enable = true;
    nginx.enable = true;
  };

  modules.shared.nfs = {
    enable = true;
    shares = ["Media"];
  };

  services.nixbot.evalMaxMemorySize = 8 * 1024;
  # Nixbot's existing cluster on worker is PostgreSQL 17; pin it so stateVersion
  # bumps don't initialize a fresh empty cluster.
  services.postgresql.package = pkgs.postgresql_17;

  nix.settings = {
    max-jobs = 4;
    cores = 3;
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
