{
  imports = [../../homeModules/server.nix];

  modules = {
    ai = {
      grok-build.enable = true;
      t3-code = {
        enable = true;
        service.enable = true;
      };
    };
  };
}
