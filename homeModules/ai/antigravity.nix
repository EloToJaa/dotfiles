{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.antigravity;
  jsonFormat = pkgs.formats.json {};
  unwrapped = pkgs.llm-agents.antigravity-cli;
  mcp_servers = lib.attrNames (
    lib.filterAttrs (_: server: lib.hm.mcp.resolveEnabled server != false)
    config.programs.antigravity-cli.mcpServers
  );
  mcp_allow = map (name: "mcp(${name}/*)") mcp_servers;
  acp_allow_args =
    lib.concatMapStringsSep " " (
      name: "--allow-mcp ${lib.escapeShellArg name}"
    )
    mcp_servers;
  acp_proxy_snippet = lib.optionalString (mcp_servers != []) ''
    if [ "\$1" = "acp" ]; then
      use_proxy=1
      for arg in "\$@"; do
        case "\$arg" in
          --login|--worker|-h|--help)
            use_proxy=0
            break
            ;;
        esac
      done
      if [ "\$use_proxy" -eq 1 ]; then
        exec ${lib.getExe pkgs.python3} ${./antigravity-acp-proxy.py} ${acp_allow_args} -- "$interp" --library-path "$lib_dir:/nix/store" "$agy_bin" "\$@"
      fi
    fi
  '';
  # agy's Linux sandbox (sbox) pivot_roots into an FHS-style rootfs without /nix/store,
  # so re-execing /proc/self/exe fails with ENOENT on the NixOS PT_INTERP and PATH tools fail.
  # Launching through the dynamic loader makes sbox's selfexec bind-mount the loader and /nix/store read-only.
  # In ACP mode (used by T3 Code), agy's in-memory settingsProvider ignores permissions.allow from
  # settings.json/config.json, so proxy stdio JSON-RPC to auto-approve configured MCP servers.
  package = pkgs.symlinkJoin {
    inherit (unwrapped) pname version meta;
    paths = [unwrapped];
    nativeBuildInputs = [pkgs.patchelf];
    postBuild = ''
            rm "$out/bin/agy"
            agy_bin="${unwrapped}/bin/agy"
            if [ -e "${unwrapped}/bin/.agy-wrapped" ]; then
              agy_bin="${unwrapped}/bin/.agy-wrapped"
            fi
            interp="$(patchelf --print-interpreter "$agy_bin")"
            lib_dir="$(dirname "$interp")"
            cat > "$out/bin/agy" <<EOF
      #!${pkgs.runtimeShell}
      export AGY_CLI_DISABLE_AUTO_UPDATE=true
      for dir in ${lib.escapeShellArg "${config.home.profileDirectory}/bin"} /run/current-system/sw/bin; do
        if [ -d "\$dir" ]; then
          resolved="\$(${lib.getExe' pkgs.coreutils "readlink"} -f "\$dir")"
          case ":\$PATH:" in
            *":\$resolved:"*) ;;
            *) export PATH="\$PATH:\$resolved" ;;
          esac
        fi
      done
      ${acp_proxy_snippet}exec "$interp" --library-path "$lib_dir:/nix/store" "$agy_bin" "\$@"
      EOF
            chmod +x "$out/bin/agy"
    '';
  };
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
      inherit package;
      mutableSettings = true;
      context.AGENTS = ./AGENTS.md;
      permissions.allow = lib.mkIf (mcp_allow != []) mcp_allow;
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
