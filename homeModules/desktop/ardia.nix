{
  lib,
  pkgs,
  config,
  inputs,
  ...
}: let
  cfg = config.modules.desktop.ardia;
  package = inputs.ardia.packages.${pkgs.stdenv.hostPlatform.system}.default;
in {
  options.modules.desktop.ardia = {
    enable = lib.mkEnableOption "Enable ardia";
    mcp.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Register the Ardia browser MCP server in the shared programs.mcp.servers registry.";
    };
  };
  config = lib.mkIf cfg.enable {
    home.packages = [package];

    programs.mcp.servers.ardia = lib.mkIf cfg.mcp.enable {
      command = lib.getExe' package "ardia-cli";
      args = ["mcp"];
    };
  };
}
