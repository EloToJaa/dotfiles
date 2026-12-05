{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.home.rex;
  leafPackage = inputs.leaf.packages.${pkgs.stdenv.hostPlatform.system}.default;
  action_path = lib.concatStringsSep ":" [
    "${config.home.profileDirectory}/bin"
    "/run/wrappers/bin"
    "/run/current-system/sw/bin"
  ];
in {
  options.modules.home.rex.leaf.enable =
    lib.mkEnableOption "leaf, a terminal document reader and diff reviewer, in Rex's command palette"
    // {default = true;};

  # Replaces `leaf rex install`, which writes a managed block into init.lua.
  config = lib.mkIf (cfg.enable && cfg.leaf.enable) {
    home.packages = [leafPackage];
    modules.home.rex.extraConfig = ''
      dofile("${inputs.leaf}/lua/leaf/init.lua").setup({
        bin = { "${lib.getExe leafPackage}" },
        path = "${action_path}",
      })
    '';
  };
}
