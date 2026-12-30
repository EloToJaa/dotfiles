{
  lib,
  osConfig,
  ...
}: {
  options.modules.ai = {
    enable = lib.mkEnableOption "Enable ai module";
    hub = {
      url = lib.mkOption {
        type = lib.types.str;
        default = "https://hub.server.elotoja.com";
        description = "CLIProxyAPI hub base URL without a path; OpenAI-compatible clients append /v1.";
      };
      apiKeyFile = lib.mkOption {
        type = lib.types.path;
        default = osConfig.clan.core.vars.generators.cliproxyapi-client.files.api-key.path;
        defaultText = lib.literalExpression "osConfig.clan.core.vars.generators.cliproxyapi-client.files.api-key.path";
        readOnly = true;
        description = "Runtime path of the hub API key every AI harness authenticates with.";
      };
    };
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
    ./computer-use.nix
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
