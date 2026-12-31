{
  config,
  lib,
  outputs,
  ...
}: let
  cfg = config.modules.homelab.syncthing;
  service = outputs.lib.homelab.mkHomelabService {
    inherit lib config;
    name = "syncthing";
    port = 8384;
    description = "Enable Syncthing";
    glance.icon = "di:syncthing";
    gatus = {
      name = "Syncthing";
      group = "services";
      path = "/rest/noauth/health";
    };
    forwardAuth = {};
  };
in {
  options.modules.homelab.syncthing = service.options;

  config = lib.mkMerge [
    service.config
    (lib.mkIf cfg.enable {
      modules.shared.syncthing = {
        enable = true;
        user = "syncthing";
        group = "syncthing";
        dataDir = toString cfg.dataDir;
        configDir = "${toString cfg.dataDir}/.config/syncthing";
        guiAddress = "127.0.0.1:${toString cfg.port}";
      };

      services.syncthing.settings.gui.insecureSkipHostcheck = true;

      clan.core.state.syncthing.folders = [
        cfg.dataDir
      ];
    })
  ];
}
