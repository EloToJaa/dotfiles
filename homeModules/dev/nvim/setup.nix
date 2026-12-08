{
  lib,
  config,
  ...
}: let
  cfg = config.modules.dev.nvim;
  use_neorex = config.modules.home.rex.enable;
  editor_command =
    if use_neorex
    then "neorex_or_nvim"
    else "nvim";
  shellAliases = {
    vim = editor_command;
    vi = editor_command;
    v = editor_command;
  };
in {
  config = lib.mkIf cfg.enable {
    home.sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
      MANPAGER = "nvim +Man!";
    };

    programs.zsh = {
      inherit shellAliases;
      # neorex only runs inside a Rex pane, so other terminals keep plain Neovim
      initContent = lib.mkIf use_neorex ''
        neorex_or_nvim() {
          if [[ -n $REX_BLOCK ]]; then
            neorex "$@"
          else
            nvim "$@"
          fi
        }
      '';
    };
  };
}
