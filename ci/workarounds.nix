{
  lib,
  pkgs,
  effects,
}: let
  pytapo_version = pkgs.home-assistant.python3Packages.pytapo.version;

  unmanaged = {
    unifi-network-mcp = {
      reason = "Its source is the unifi-mcp flake input, so the input update bumps the source and package metadata together.";
      removeWhen = "Never, while its source stays a flake input.";
    };
    yamtrack = {
      reason = "Its source is a flake input, so the input update bumps the source and package metadata together.";
      removeWhen = "Never, while its source stays a flake input.";
    };
    tmux-smart-splits = {
      reason = "smart-splits.nvim v3.0.0 moved every multiplexer backend into a separate repository and deleted the smart-splits.tmux file this plugin loads. A bump would still build, since mkTmuxPlugin never checks that the file exists, but leave tmux navigation dead at runtime.";
      removeWhen = "The package follows the repository that now hosts the tmux backend.";
    };
    tapo-control = {
      reason = "7.2.7 requires pytapo 3.4.26 and imports modules missing from older pytapo, which the guard in pkgs/tapo-control refuses to paper over. Updating it daily only produced a failing effect.";
      removeWhen = "nixpkgs ships pytapo 3.4.26 or newer.";
      check = lib.boolToString (lib.versionAtLeast pytapo_version "3.4.26");
    };
  };

  checked = lib.filterAttrs (_: workaround: workaround ? check) unmanaged;

  checkEffect = effects.mkEffect {
    name = "check-workarounds";
    secretsMap.git.type = "GitToken";
    inputs = with pkgs; [gh jq];
    effectScript = ''
      set -euo pipefail
      export GH_TOKEN="$(jq -er '.git.data.token' "$HERCULES_CI_SECRETS_JSON")"
      removable=()
      ${lib.concatStrings (lib.mapAttrsToList (name: workaround: ''
          if ${workaround.check}; then
            removable+=(${lib.escapeShellArg "${name}: ${workaround.removeWhen}"})
          fi
        '')
        checked)}
      if [[ ''${#removable[@]} -eq 0 ]]; then exit 0; fi
      echo "Workarounds in ci/workarounds.nix that can be removed:" >&2
      printf ' - %s\n' "''${removable[@]}" >&2
      exit 1
    '';
  };
in {
  unmanaged = builtins.attrNames unmanaged;
  inherit checkEffect;
}
