{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.grok-build;
  inherit (config.modules.ai) hub;
  hub_url = "${hub.url}/v1";
  toml = pkgs.formats.toml {};
  # the hub's API key is a secret: the wrapper reads it from the shared `cliproxyapi-client`
  # clan vars generator at runtime and writes ~/.grok/auth.json (the format the
  # CLIProxyAPI docs describe), so it stays out of the store
  write_auth = pkgs.writeShellScript "grok-write-auth" ''
    set -euo pipefail
    jq=${lib.getExe pkgs.jq}
    key="$(${lib.getExe' pkgs.coreutils "cat"} ${lib.escapeShellArg (toString hub.apiKeyFile)})"
    dir="''${GROK_HOME:-$HOME/.grok}"
    auth="$dir/auth.json"
    current=""
    if [ -f "$auth" ]; then
      current="$("$jq" -r '.["xai::api_key"].key // empty' "$auth" 2>/dev/null || true)"
    fi
    if [ "$current" != "$key" ]; then
      ${lib.getExe' pkgs.coreutils "mkdir"} -p "$dir"
      (
        umask 077
        tmp="$(${lib.getExe' pkgs.coreutils "mktemp"} "$dir/auth.json.XXXXXX")"
        trap '${lib.getExe' pkgs.coreutils "rm"} -f "$tmp"' EXIT
        "$jq" -nc \
          --arg key "$key" \
          --arg created "$(${lib.getExe' pkgs.coreutils "date"} -u +%Y-%m-%dT%H:%M:%SZ)" \
          '{"xai::api_key":{key:$key,auth_mode:"api_key",create_time:$created,user_id:"",email:null,coding_data_retention_opt_out:true}}' \
          > "$tmp"
        ${lib.getExe' pkgs.coreutils "mv"} -f "$tmp" "$auth"
        trap - EXIT
      )
    fi
    printf '%s' "$key"
  '';
  package = pkgs.symlinkJoin {
    inherit (pkgs.llm-agents.grok) pname version meta;
    paths = [pkgs.llm-agents.grok];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      for bin in grok agent cursor-agent gork; do
        if [ -e "$out/bin/$bin" ]; then
          wrapProgram "$out/bin/$bin" \
            --run 'export XAI_API_KEY="$(${write_auth})"'
        fi
      done
    '';
  };
  mcp_servers =
    lib.mapAttrs (
      _: server:
        lib.filterAttrs (_: value: value != null && value != [] && value != {}) {
          inherit (server) command args env url headers enabled;
        }
    )
    config.programs.mcp.servers;
  skill_files =
    lib.mapAttrs' (
      name: source:
        lib.nameValuePair ".grok/skills/${name}" {inherit source;}
    )
    config.modules.ai.skills;
in {
  options.modules.ai.grok-build.enable = lib.mkEnableOption "Enable Grok Build CLI module";

  config = lib.mkIf cfg.enable {
    home.packages = [package];
    home.file =
      skill_files
      // {
        ".grok/AGENTS.md".source = ./AGENTS.md;
        # models are fetched from the hub's /v1/models, none are listed here
        ".grok/config.toml".source = toml.generate "grok-config.toml" (
          {
            features = {
              remote_fetch = true;
              telemetry = false;
            };
            diagnostics.error_reporting = false;
            endpoints = {
              models_base_url = hub_url;
              models_list_url = "${hub_url}/models";
              # grok only trusts XAI_API_KEY on x.ai hosts or this URL; without it the key
              # probe fails and every run reports "Not signed in"
              xai_api_base_url = hub_url;
            };
            # the first listed model (claude-3-5-haiku) is not served by the hub (404)
            models.default = "grok-4.7";
          }
          // lib.optionalAttrs (config.programs.mcp.enable && mcp_servers != {}) {
            inherit mcp_servers;
          }
        );
      };
  };
}
