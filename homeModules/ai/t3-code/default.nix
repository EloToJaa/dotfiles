{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.t3-code;
  t3codePackages = pkgs.unstable.llm-agents;
  jsonFormat = pkgs.formats.json {};
  userdata_dir = "${config.home.homeDirectory}/.t3/userdata";
  settings_path = "${userdata_dir}/settings.json";
  secrets_stamp_path = "${userdata_dir}/.nix-secrets.sha256";
  managed_antigravity_dir = "${config.home.homeDirectory}/.t3/tools/antigravity-acp";
  inherit (config.modules) ai;
  inherit (ai) hub;
  hub_source = "cliproxy-${lib.removePrefix "https://" hub.url}";
  provider_enabled = {
    antigravity = ai.antigravity.enable;
    cursor = ai.grok-build.enable;
    claudeAgent = ai.claude.enable;
    codex = ai.codex.enable;
  };
  hub_key_path = osConfig.clan.core.vars.generators.cliproxyapi-management.files.management-key.path;
  static_settings = jsonFormat.generate "t3code-user-settings.json" (
    lib.recursiveUpdate (lib.importJSON ./settings.json) {
      # secrets are injected out-of-store by t3codeSettings below
      usageLimitSources.${hub_source} = {
        kind = "cliproxy";
        url = hub.url;
        enabled = true;
      };
      textGenerators.hub = {
        kind = "openaiCompatible";
        label = "Hub";
        baseUrl = "${hub.url}/v1";
        enabled = true;
      };
      providerInstances = lib.mapAttrs (_: enabled: {inherit enabled;}) provider_enabled;
    }
  );
  service_args =
    [
      "serve"
      "--host"
      "127.0.0.1"
      "--port"
      (toString cfg.service.port)
      "--base-dir"
      "${config.home.homeDirectory}/.t3"
    ]
    ++ lib.optionals cfg.service.tailscaleServe.enable [
      "--tailscale-serve"
      "--tailscale-serve-port"
      (toString cfg.service.tailscaleServe.port)
    ];
in {
  options.modules.ai.t3-code = {
    enable = lib.mkEnableOption "Enable T3 Code module";
    desktop.enable = lib.mkEnableOption "Enable T3 Code desktop client";
    service = {
      enable = lib.mkEnableOption "Run the T3 Code backend as a persistent user service";
      port = lib.mkOption {
        type = lib.types.port;
        default = 3773;
        description = "Local HTTP port for the T3 Code backend.";
      };
      tailscaleServe = {
        enable = lib.mkEnableOption "Publish the T3 Code backend over Tailscale HTTPS";
        port = lib.mkOption {
          type = lib.types.port;
          default = 443;
          description = "HTTPS port for Tailscale Serve.";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages =
      [pkgs.unstable.nodejs_26] # remote environments
      ++ lib.optionals cfg.desktop.enable [t3codePackages.t3code-desktop];
    programs.t3code = {
      enable = true;
      package = t3codePackages.t3code;
      # settings.json is merged idempotently by t3codeSettings below so unchanged
      # activations don't touch the file and force T3 Code to retire active sessions
      clientSettings = lib.importJSON ./client-settings.json;
      keybindings = lib.importJSON ./keybindings.json;
    };

    home.activation.t3codeSettings = lib.hm.dag.entryAfter ["linkGeneration"] ''
      (
        set -euo pipefail
        umask 077

        jq=${lib.getExe pkgs.jq}
        cmp=${lib.getExe' pkgs.diffutils "cmp"}
        chmod=${lib.getExe' pkgs.coreutils "chmod"}
        cp=${lib.getExe' pkgs.coreutils "cp"}
        cut=${lib.getExe' pkgs.coreutils "cut"}
        dirname=${lib.getExe' pkgs.coreutils "dirname"}
        mkdir=${lib.getExe' pkgs.coreutils "mkdir"}
        mktemp=${lib.getExe' pkgs.coreutils "mktemp"}
        mv=${lib.getExe' pkgs.coreutils "mv"}
        rm=${lib.getExe' pkgs.coreutils "rm"}
        sha256sum=${lib.getExe' pkgs.coreutils "sha256sum"}

        settings=${lib.escapeShellArg settings_path}
        stamp=${lib.escapeShellArg secrets_stamp_path}
        static_file=${lib.escapeShellArg (toString static_settings)}
        hub_key_file=${lib.escapeShellArg hub_key_path}
        hub_api_key_file=${lib.escapeShellArg hub.apiKeyFile}
        hub_source=${lib.escapeShellArg hub_source}
        redacted='••••••'

        if [ -L "$settings" ]; then
          echo "T3 Code: $settings is a symlink; refusing to overwrite" >&2
          exit 1
        fi

        workdir=$("$mktemp" -d)
        staged=""
        staged_stamp=""
        cleanup() {
          "$rm" -rf "$workdir" "$staged" "$staged_stamp"
        }
        trap cleanup EXIT

        merged="$workdir/merged.json"
        if [ -s "$settings" ]; then
          if ! "$jq" -e 'type == "object"' "$settings" >/dev/null 2>&1; then
            echo "T3 Code: $settings is not valid JSON; refusing to overwrite" >&2
            exit 1
          fi
          "$jq" --slurpfile static "$static_file" '
            (. * $static[0])
            | del(.providerInstances.grok)
            | .textGenerationModelSelection = $static[0].textGenerationModelSelection
            | .sourceControlWriterModelSelection = $static[0].sourceControlWriterModelSelection
            | .speechPostProcessingModelSelection = $static[0].speechPostProcessingModelSelection
          ' "$settings" > "$merged"
        else
          "$jq" -n --slurpfile static "$static_file" '$static[0]' > "$merged"
        fi

        prev_stamp='{}'
        if [ -f "$stamp" ] && "$jq" -e 'type == "object"' "$stamp" >/dev/null 2>&1; then
          prev_stamp=$("$jq" -cS . "$stamp")
        fi
        next_stamp="$prev_stamp"

        inject_secret() {
          local stamp_key="$1"
          local secret_file="$2"
          local read_expr="$3"
          local write_expr="$4"

          if [ ! -r "$secret_file" ]; then
            echo "T3 Code: $secret_file is not readable, skipping $stamp_key" >&2
            return 0
          fi

          local value hash prev cur
          value=$("$jq" -Rs 'sub("\\s+$"; "")' "$secret_file")
          hash=$(printf '%s' "$value" | "$jq" -r '.' | "$sha256sum" | "$cut" -d' ' -f1)
          prev=$(printf '%s' "$prev_stamp" | "$jq" -r --arg k "$stamp_key" '.[$k] // ""')
          cur=$("$jq" -r --arg id "$hub_source" "$read_expr" "$merged")

          if [ "$cur" != "$redacted" ] || [ "$hash" != "$prev" ]; then
            "$jq" --arg id "$hub_source" --argjson val "$value" "$write_expr" "$merged" > "$workdir/next.json"
            "$mv" -f "$workdir/next.json" "$merged"
          fi

          next_stamp=$(printf '%s' "$next_stamp" | "$jq" -cS --arg k "$stamp_key" --arg v "$hash" '.[$k] = $v')
        }

        inject_secret \
          "hub_management_key" \
          "$hub_key_file" \
          '.usageLimitSources[$id].managementKey // ""' \
          '.usageLimitSources[$id].managementKey = $val'

        inject_secret \
          "hub_api_key" \
          "$hub_api_key_file" \
          '.textGenerators.hub.apiKey // ""' \
          '.textGenerators.hub.apiKey = $val'

        needs_write=1
        if [ -f "$settings" ]; then
          "$jq" -S . "$settings" > "$workdir/cur.canonical.json"
          "$jq" -S . "$merged" > "$workdir/new.canonical.json"
          if "$cmp" -s "$workdir/cur.canonical.json" "$workdir/new.canonical.json"; then
            needs_write=0
          fi
        fi

        if [ "$needs_write" -eq 1 ]; then
          if [[ -v DRY_RUN ]]; then
            echo "Would update $settings"
          else
            "$mkdir" -p "$("$dirname" "$settings")"
            staged=$("$mktemp" "$settings.XXXXXXXX")
            "$cp" "$merged" "$staged"
            "$chmod" 600 "$staged"
            "$mv" -f "$staged" "$settings"
            staged=""
          fi
        fi

        if [ "$next_stamp" != "$prev_stamp" ] && [[ ! -v DRY_RUN ]]; then
          "$mkdir" -p "$("$dirname" "$stamp")"
          staged_stamp=$("$mktemp" "$stamp.XXXXXXXX")
          printf '%s\n' "$next_stamp" > "$staged_stamp"
          "$chmod" 600 "$staged_stamp"
          "$mv" -f "$staged_stamp" "$stamp"
          staged_stamp=""
        fi
      )
    '';

    # Remove any T3-downloaded Antigravity runtime now that `agy` is provided on PATH;
    # T3 locks its version directories read-only (0500) and blocks UI removal while binaryPath is set.
    home.activation.t3codeRemoveManagedAntigravity = lib.mkIf config.modules.ai.antigravity.enable (
      lib.hm.dag.entryAfter ["t3codeSettings"] ''
        managed_dir=${lib.escapeShellArg managed_antigravity_dir}
        if [ -e "$managed_dir" ] || [ -L "$managed_dir" ]; then
          if [[ -v DRY_RUN ]]; then
            echo "Would remove T3-managed Antigravity runtime at $managed_dir"
          else
            if [ -d "$managed_dir" ] && [ ! -L "$managed_dir" ]; then
              ${lib.getExe' pkgs.coreutils "chmod"} -R u+w "$managed_dir"
            fi
            ${lib.getExe' pkgs.coreutils "rm"} -rf "$managed_dir"
          fi
        fi
      ''
    );

    # Electron can't register itself in the read-only Home Manager mimeapps.list,
    # so browsers never route T3 Connect's t3code:// OAuth callback to the app.
    xdg.mimeApps.defaultApplications = lib.mkIf cfg.desktop.enable {
      "x-scheme-handler/t3code" = "t3code.desktop";
    };

    systemd.user.services.t3code = lib.mkIf cfg.service.enable {
      Unit.Description = "T3 Code backend";
      Service = {
        WorkingDirectory = config.home.homeDirectory;
        Environment = [
          "T3CODE_NO_BROWSER=1"
          "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
        ];
        # Check Serve permissions before launch: T3 only logs proxy setup failures.
        ExecStartPre = lib.optionals cfg.service.tailscaleServe.enable [
          "${lib.getExe pkgs.unstable.tailscale} wait --timeout=60s"
          "${lib.getExe pkgs.unstable.tailscale} serve --bg --https=${toString cfg.service.tailscaleServe.port} http://127.0.0.1:${toString cfg.service.port}"
        ];
        ExecStart = "${lib.getExe config.programs.t3code.package} ${lib.escapeShellArgs service_args}";
        Restart = "always";
        RestartSec = 5;
        TimeoutStartSec = 120;
      };
      Install.WantedBy = ["default.target"];
    };
  };
}
