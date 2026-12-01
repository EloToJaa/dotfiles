{
  lib,
  fetchFromGitHub,
  tmuxPlugins,
}:
tmuxPlugins.mkTmuxPlugin {
  pluginName = "smart-splits";
  rtpFilePath = "smart-splits.tmux";
  version = "0-unstable-2026-10-02";

  src = fetchFromGitHub {
    owner = "smart-splits-nvim";
    repo = "backend-tmux";
    rev = "9e9e6aa9b3eb7a8d3896a993611622ac97abff52";
    hash = "sha256-RcJdM6wFHZOEOK+cXVIT10anktqGgIilPmojFpdY+4g=";
  };

  meta = {
    description = "Tmux side of smart-splits.nvim: seamless navigation and resizing across tmux panes and Neovim splits";
    homepage = "https://github.com/smart-splits-nvim/backend-tmux";
    license = lib.licenses.mit;
    maintainers = [];
    platforms = lib.platforms.all;
  };
}
