{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.home.sesh;
  rex_enabled = config.modules.home.rex.enable;
  action_path = lib.concatStringsSep ":" [
    "${config.home.profileDirectory}/bin"
    "/run/wrappers/bin"
    "/run/current-system/sw/bin"
  ];
in {
  options.modules.home.sesh = {
    enable = lib.mkEnableOption "Enable sesh";
  };

  config = lib.mkIf cfg.enable {
    programs.sesh = {
      enable = true;
      package = pkgs.sesh;
      enableAlias = false;
      enableTmuxIntegration = config.modules.home.tmux.enable;
      fzfPackage = null;
      zoxidePackage = null;
      settings = lib.mkIf rex_enabled {
        multiplexer = "rex";
        rex.all_hosts = true;
      };
    };

    modules.home.rex.extraConfig = lib.mkIf rex_enabled ''
      do
        local unpack = table.unpack or unpack
        local sesh_bin = "${lib.getExe pkgs.sesh}"

        local function run_sesh(ctx, args)
          local cmd = { sesh_bin }
          for _, arg in ipairs(args) do
            cmd[#cmd + 1] = arg
          end
          local result = rex.exec(cmd, {
            env = {
              HOME = "${config.home.homeDirectory}",
              PATH = "${action_path}",
              REX_BLOCK = ctx.block_id or "rex",
              SESH_REX_CLIENT = ctx.client_id or "",
            },
            timeout = 10,
          })
          if result == nil or not result.ok then
            error(result and result.stderr or ("sesh " .. args[1] .. " failed"), 0)
          end
          return result.stdout
        end

        local function sesh_popup(ctx, args, bounds)
          local cmd = { "env", "SESH_REX_CLIENT=" .. (ctx.client_id or ""), "sesh", unpack(args) }
          local _, err = rex.session.new_layer({
            bounds = bounds,
            focus = true,
            layout = rex.layout.block({
              flavor = "com.superlogical.terminal.shell",
              options = { command = cmd },
            }),
          })
          if err ~= nil then
            error(err, 0)
          end
        end

        rex.action({
          name = "sesh_pick",
          title = "Sesh Picker",
          category = "Sessions",
          run = function(ctx)
            sesh_popup(ctx, { "picker", "--icons" }, { 0.1, 0.1, 0.8, 0.8 })
          end,
        })

        rex.action({
          name = "sesh_url",
          title = "Sesh Open URLs",
          category = "Sessions",
          run = function(ctx)
            if run_sesh(ctx, { "url", "--list", "--history", "2000" }):match("^%s*$") then
              error("No URLs in this pane", 0)
            end
            sesh_popup(ctx, { "url", "--history", "2000" }, { 0.25, 0.1, 0.5, 0.8 })
          end,
        })

        rex.action({
          name = "sesh_last",
          title = "Sesh Last Session",
          category = "Sessions",
          run = function(ctx)
            run_sesh(ctx, { "last" })
          end,
        })

        rex.bind("ctrl+a>e", "sesh_pick")
        rex.bind("ctrl+a>l", "sesh_last")
        rex.bind("ctrl+a>u", "sesh_url")
      end
    '';
  };
}
