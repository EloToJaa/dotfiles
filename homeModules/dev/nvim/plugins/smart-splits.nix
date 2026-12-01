{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.lib.nixvim) mkRaw;
  cfg = config.modules.dev.nvim.plugins.smart-splits;
in {
  options.modules.dev.nvim.plugins.smart-splits = {
    enable = lib.mkEnableOption "Enable smart-splits";
  };
  config = lib.mkIf cfg.enable {
    programs.nixvim = {
      plugins.smart-splits = {
        enable = true;
        package = pkgs.unstable.vimPlugins.smart-splits-nvim;
        settings = {
          ignored_buftypes = [
            "nofile"
            "quickfix"
            "prompt"
          ];
          ignored_filetypes = [
            "NvimTree"
          ];
          resize = {
            amount = 3;
            ignored_events = [
              "BufEnter"
              "WinEnter"
            ];
          };
          move = {
            at_edge = "wrap";
            same_row = false;
          };
          swap.move_cursor = false;
          mux = {
            backend = [
              "smart-splits-backend-tmux"
              "smart-splits-backend-rex"
            ];
            warn_if_unusable = false;
          };
          log.level = "info";
        };
      };
      extraPlugins = with pkgs; [
        smart-splits-backend-tmux
        smart-splits-backend-rex
      ];
      keymaps = [
        {
          mode = "n";
          key = "<A-h>";
          action = mkRaw "require('smart-splits').resize_left";
          options.desc = "Resize left";
        }
        {
          mode = "n";
          key = "<A-j>";
          action = mkRaw "require('smart-splits').resize_down";
          options.desc = "Resize down";
        }
        {
          mode = "n";
          key = "<A-k>";
          action = mkRaw "require('smart-splits').resize_up";
          options.desc = "Resize up";
        }
        {
          mode = "n";
          key = "<A-l>";
          action = mkRaw "require('smart-splits').resize_right";
          options.desc = "Resize right";
        }
        {
          mode = "n";
          key = "<C-h>";
          action = mkRaw "require('smart-splits').move_cursor_left";
          options.desc = "Move cursor left";
        }
        {
          mode = "n";
          key = "<C-j>";
          action = mkRaw "require('smart-splits').move_cursor_down";
          options.desc = "Move cursor down";
        }
        {
          mode = "n";
          key = "<C-k>";
          action = mkRaw "require('smart-splits').move_cursor_up";
          options.desc = "Move cursor up";
        }
        {
          mode = "n";
          key = "<C-l>";
          action = mkRaw "require('smart-splits').move_cursor_right";
          options.desc = "Move cursor right";
        }
        {
          mode = "n";
          key = "<leader><leader>h";
          action = mkRaw "require('smart-splits').swap_buf_left";
          options.desc = "Swap buffer left";
        }
        {
          mode = "n";
          key = "<leader><leader>j";
          action = mkRaw "require('smart-splits').swap_buf_down";
          options.desc = "Swap buffer down";
        }
        {
          mode = "n";
          key = "<leader><leader>k";
          action = mkRaw "require('smart-splits').swap_buf_up";
          options.desc = "Swap buffer up";
        }
        {
          mode = "n";
          key = "<leader><leader>l";
          action = mkRaw "require('smart-splits').swap_buf_right";
          options.desc = "Swap buffer right";
        }
      ];
    };
  };
}
