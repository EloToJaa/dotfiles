{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.codex;
  inherit (config.modules.ai) hub;
in {
  options.modules.ai.codex = {
    enable = lib.mkEnableOption "Enable Codex module";
  };

  config = lib.mkIf cfg.enable {
    programs.zsh.zsh-abbr.abbreviations = {
      cx = "codex";
      cxr = "codex resume";
    };
    programs.codex = {
      enable = true;
      # CLIPROXY_API_KEY is a secret: the wrapper reads it from the shared
      # `cliproxyapi-client` clan vars generator at runtime so it stays out of the store
      package = pkgs.symlinkJoin {
        inherit (pkgs.llm-agents.codex) pname version meta;
        paths = [pkgs.llm-agents.codex];
        nativeBuildInputs = [pkgs.makeWrapper];
        postBuild = ''
          wrapProgram $out/bin/codex \
            --run 'export CLIPROXY_API_KEY="$(cat ${hub.apiKeyFile})"'
        '';
      };
      context = ./AGENTS.md;
      settings = {
        model = "gpt-6-sol";
        model_reasoning_effort = "medium";
        approvals_reviewer = "auto_review";
        model_provider = "cliproxyapi";
        model_providers.cliproxyapi = {
          name = "Hub";
          base_url = "${hub.url}/v1";
          env_key = "CLIPROXY_API_KEY";
          wire_api = "responses";
          requires_openai_auth = false;
          supports_websockets = true;
        };

        analytics.enabled = false;

        features = {
          memories = true;
          prevent_idle_sleep = true;
        };

        projects."${config.home.homeDirectory}/code/dotfiles".trust_level = "trusted";

        memories = {
          use_memories = true;
          generate_memories = true;
        };

        tui = {
          vim_mode_default = true;
          notifications = true;
          status_line = [
            "model-with-reasoning"
            "current-dir"
            "git-branch"
            "pull-request-number"
            "context-used"
            "total-output-tokens"
          ];
          status_line_use_colors = true;
        };
      };
    };
  };
}
