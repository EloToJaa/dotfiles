{lib, ...}: {
  options.modules.ai = {
    enable = lib.mkEnableOption "Enable ai module";
    skills = lib.mkOption {
      type = lib.types.attrsOf (lib.types.either lib.types.path lib.types.str);
      default = {};
      description = ''
        Shared agent skill registry. Add a skill here once and the enabled
        adapters expose it to Claude Code, opencode, pi, and future agents.
      '';
    };
  };
  imports = [
    ./antigravity.nix
    ./crash.nix
    ./grafana.nix
    ./claude
    ./ollama.nix
    ./codex.nix
    ./grok-bot.nix
    ./grok-build.nix
    ./hermes-desktop.nix
    ./mcp.nix
    ./memory.nix
    ./opencode.nix
    ./pi.nix
    ./skills.nix
    ./t3-code
    ./truenas.nix
    ./unifi.nix
    ./virtual-display.nix
    ./workmux.nix
  ];
}
