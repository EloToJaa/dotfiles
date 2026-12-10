{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.antigravity;
  jsonFormat = pkgs.formats.json {};
in {
  options.modules.ai.antigravity = {
    enable = lib.mkEnableOption "Enable Antigravity CLI module";
    hooks = lib.mkOption {
      inherit (jsonFormat) type;
      default = {};
      description = "Global Antigravity hooks merged into ~/.gemini/config/hooks.json.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.antigravity-cli = {
      enable = true;
      package = pkgs.llm-agents.antigravity-cli;
      mutableSettings = true;
      context.AGENTS = ./AGENTS.md;
      settings = {
        agentMode = "auto";
        altScreenMode = "always";
        editorMode = "vim";
        useTerminalCursor = true;
        notifications = true;
        usageIndicators = ["context" "quota" "reset"];
      };
    };

    home.activation.antigravityHooks = lib.mkIf (cfg.hooks != {}) (
      lib.hm.dag.entryAfter ["linkGeneration"] (
        lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          jqOperation = "$dynamic * $static";
          path = "${config.home.homeDirectory}/.gemini/config/hooks.json";
          staticSettings = jsonFormat.generate "antigravity-cli-hooks.json" cfg.hooks;
          mode = "600";
        }
      )
    );
  };
}
