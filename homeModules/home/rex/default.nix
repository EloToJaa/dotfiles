{
  config,
  inputs,
  lib,
  osConfig,
  pkgs,
  ...
}: let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.modules.home.rex;
  # rustc overflowed its stack compiling zbus 6.1.0 on worker. Since 0.15.1 the
  # release test binary fails to link (relocation truncated to fit:
  # R_X86_64_GOTPCREL in wgpu_core), so upstream's test suite is skipped.
  rexRunePackage = inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
    env = (old.env or {}) // {RUST_MIN_STACK = "33554432";};
    doCheck = false;
  });
  workspace_path = "${config.xdg.configHome}/rex-rune/workspace.json";
  neorex = inputs.neorex.packages.${pkgs.stdenv.hostPlatform.system}.default;
  # https://github.com/alexrlocke/neorex#pickers-in-rexs-command-palette
  neorex_actions = ''
    dofile("${neorex}/share/neorex/runtime/rex/neorex.lua")
  '';
in {
  options.modules.home.rex = {
    enable = mkEnableOption "Enable rex terminal multiplexer";
    server.enable = mkEnableOption "Run a personal rex server as a systemd user service";
    client.enable = mkEnableOption "Install the unofficial Rex Rune desktop client";
    config = mkOption {
      type = types.nullOr (types.either types.lines types.path);
      default = ./rex.lua;
      description = "Lua configuration written to ~/.config/rex/init.lua";
    };
    extraConfig = mkOption {
      type = types.lines;
      default = "";
      description = "Lua appended to the Rex configuration";
    };
  };
  imports = [./leaf.nix];
  config = lib.mkIf cfg.enable {
    programs.rex = {
      enable = true;
      config = lib.mkIf (cfg.config != null) (lib.concatLines [
        (
          if builtins.isPath cfg.config
          then builtins.readFile cfg.config
          else cfg.config
        )
        neorex_actions
        cfg.extraConfig
      ]);
      # the guard is added through home-manager's ~/.ssh/config, which is unmanaged here
      sshGuard = lib.mkDefault config.programs.ssh.enable;
    };
    services.rex.enable = cfg.server.enable;
    # The host enables lingering for this user (nixosModules/base/user.nix), so the
    # module's unconditional `loginctl enable-linger` warning does not apply.
    # This also drops any other home-manager warnings, because they cannot be filtered.
    warnings = lib.mkIf (cfg.server.enable && (osConfig.users.users.${config.home.username}.linger or false)) (lib.mkForce []);
    home.packages =
      [neorex]
      ++ lib.optionals cfg.client.enable [rexRunePackage];

    # Seed missing defaults into the live file so UI edits and client state persist across activations
    home.activation.rexRuneWorkspace = lib.mkIf cfg.client.enable (lib.hm.dag.entryAfter ["writeBoundary"] ''
      workspace=${lib.escapeShellArg workspace_path}
      if [[ -v DRY_RUN ]]; then
        echo "Would seed missing Rex Rune defaults into $workspace"
      else
        ${lib.getExe' pkgs.coreutils "mkdir"} -p "$(${lib.getExe' pkgs.coreutils "dirname"} "$workspace")"
        merge_expr='(if (.[0] | has("font_size")) and (.[0] | has("font_size_unit") | not) then .[1] | del(.font_size_unit) else .[1] end) + .[0]'
        if ! ([ -s "$workspace" ] && ${lib.getExe pkgs.jq} -e -s ".[0] == ($merge_expr)" "$workspace" ${./rex-rune.json} >/dev/null 2>&1); then
          tmp=$(${lib.getExe' pkgs.coreutils "mktemp"} "$workspace.XXXXXXXX")
          if ${lib.getExe pkgs.jq} -s "$merge_expr" <([ -s "$workspace" ] && ${lib.getExe' pkgs.coreutils "cat"} "$workspace" || echo '{}') ${./rex-rune.json} > "$tmp"; then
            ${lib.getExe' pkgs.coreutils "mv"} -f "$tmp" "$workspace"
          else
            ${lib.getExe' pkgs.coreutils "rm"} -f "$tmp"
            echo "Rex Rune: failed to seed defaults into $workspace" >&2
          fi
        fi
      fi
    '');
  };
}
