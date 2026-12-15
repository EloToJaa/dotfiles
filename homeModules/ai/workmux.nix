{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.workmux;
  workmux = inputs.workmux-skills;
  agent = "agy";
  yaml = pkgs.formats.yaml {};
in {
  options.modules.ai.workmux = {
    enable = lib.mkEnableOption "Enable workmux module";
  };
  config = lib.mkIf cfg.enable {
    home.packages = with pkgs; [
      llm-agents.workmux
    ];
    home.sessionVariables.WORKMUX_BACKEND = lib.mkIf config.modules.home.rex.enable "rex";
    modules.home.rex.extraConfig = lib.mkIf config.modules.home.rex.enable ''
      rex.bind("ctrl+a>a", "popup", { command = { "workmux", "dashboard" } })
      rex.bind("ctrl+a>b", "run_detached", { command = { "workmux", "sidebar" } })
      rex.bind("ctrl+a>shift+l", "run_detached", { command = { "workmux", "last-done" } })
      rex.bind("ctrl+a>tab", "run_detached", { command = { "workmux", "last-agent" } })
    '';
    programs.zsh.zsh-abbr.abbreviations = {
      wm = "workmux";
    };

    xdg.configFile = {
      "opencode/plugins/workmux-status.ts".source = "${workmux}/resources/opencode/plugins/workmux-status.ts";
      "opencode/package.json".source = "${workmux}/resources/opencode/package.json";
    };
    modules.ai.skills = lib.genAttrs [
      "coordinator"
      "merge"
      "open-pr"
      "rebase"
      "workmux"
      "worktree"
    ] (name: "${workmux}/skills/${name}");

    xdg.configFile."workmux/config.yaml".source = yaml.generate "workmux-config.yaml" {
      merge_strategy = "rebase";
      nerdfont = true;
      theme = "dark";
      mode = "window";
      main_branch = "main";
      worktree_dir = "~/.worktrees/{project}";
      worktree_naming = "basename";
      panes = [
        {command = "nvim";}
        {
          command = agent;
          split = "horizontal";
          focus = true;
        }
        {split = "vertical";}
      ];
      status_icons = {
        working = "🤖";
        waiting = "💬";
        done = "✅";
      };
    };

    modules.ai.antigravity.hooks.workmux-status = {
      PreInvocation = [
        {
          type = "command";
          command = "workmux register-agent >/dev/null 2>&1 || true; printf '{}\\n'";
        }
        {
          type = "command";
          command = "workmux set-window-status working >/dev/null 2>&1 || true; printf '{}\\n'";
        }
      ];
      Stop = [
        {
          type = "command";
          command = "workmux set-window-status done >/dev/null 2>&1 || true; printf '{}\\n'";
        }
      ];
    };
  };
}
