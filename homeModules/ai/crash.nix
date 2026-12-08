{
  config,
  host,
  lib,
  pkgs,
  settings,
  ...
}: let
  inherit (settings) dotfilesDirectory;
  cfg = config.modules.ai.crash;
  stateDir = "${config.home.homeDirectory}/.local/state/ai-crash";
  skill = ./skills/diagnose-crash/SKILL.md;
  t3 = lib.getExe' config.programs.t3code.package "t3";
  runtimePath = lib.makeBinPath [pkgs.unstable.python314 pkgs.unstable.bun];

  diagnose-crash = pkgs.writeShellScriptBin "diagnose-crash" ''
    set -euo pipefail

    pid=''${1:?usage: diagnose-crash <pid> [comm] [exe] [signal]}
    [[ $pid =~ ^[0-9]+$ ]] || {
      echo "Not a PID: $pid" >&2
      exit 1
    }

    comm=''${2:-unknown}
    exe=''${3:-unknown}
    signal=''${4:-unknown}
    when=$(coredumpctl list "$pid" --no-pager --no-legend 2>/dev/null | tail -1 | cut -d' ' -f1-4) || true
    when=''${when:-unknown}
    branch="fix/crash-''${comm//[^A-Za-z0-9._-]/-}-$pid"

    prompt=$(cat <<PROMPT
    A process crashed on ${host} and I want it diagnosed and fixed.

    What systemd-coredump recorded:
      process:  $comm
      PID:      $pid
      binary:   $exe
      signal:   $signal
      time:     $when

    Use the diagnose-crash skill at ${skill}. You are in a fresh worktree of
    the dotfiles repo that configures this machine (host ${host}) on branch
    $branch; read AGENTS.md first.

    1. Diagnose: establish the facts from the core dump and report evidence
       separately from inference. Delete any temporary core dump after
       inspection.
    2. Restore service on ${host}: apply a manual fix or workaround so the
       affected program runs again, verify it, and list every change you made
       and how to undo it.
    3. If the root cause belongs in the dotfiles config, fix it on this
       branch, run nix fmt and build the ${host} toplevel, and open a PR
       without auto-merge. Do not deploy.
    PROMPT
    )

    export PATH="${runtimePath}:$PATH"
    base=main
    ${lib.getExe pkgs.git} -C ${dotfilesDirectory} fetch --quiet origin main && base=origin/main

    # Adding an existing project may fail; the thread start below is what matters.
    ${t3} project add ${dotfilesDirectory} >/dev/null 2>&1 || true
    ${t3} thread start --title "Fix crash: $comm ($pid)" \
      --worktree "$base" --branch "$branch" \
      ${dotfilesDirectory} "$prompt"
    exec ${t3} app ${dotfilesDirectory}
  '';

  crash-watch = pkgs.writeShellScriptBin "ai-crash-watch" ''
    set -uo pipefail

    readonly message_id=fc2e22bc6ee647b6b90729ab34a250b1
    readonly dedupe_seconds=''${AI_CRASH_DEDUPE_SECONDS:-60}
    declare -A last_notified

    announce() {
      local comm=$1 pid=$2 exe=$3 signal=$4 action
      action=$(${pkgs.libnotify}/bin/notify-send --urgency=critical --wait \
        --action=diagnose="Diagnose with AI" \
        "Process crashed: $comm" "Click to diagnose with AI") || return 1
      [[ $action == diagnose ]] || return 0
      ${pkgs.unstable.ghostty}/bin/ghostty -e ${diagnose-crash}/bin/diagnose-crash "$pid" "$comm" "$exe" "$signal" &
    }

    journalctl -f -n 0 -o json "MESSAGE_ID=$message_id" |
      while IFS= read -r entry; do
        IFS=$'\t' read -r uid comm pid exe signal < <(
          ${pkgs.jq}/bin/jq -r '[(._UID // "-"), (.COREDUMP_COMM // "-"),
            (.COREDUMP_PID // "-"), (.COREDUMP_EXE // "-"),
            (.COREDUMP_SIGNAL_NAME // "-")] | @tsv' <<<"$entry" 2>/dev/null
        )

        [[ $pid =~ ^[0-9]+$ && $uid == "$UID" ]] || continue
        [[ $exe == /* ]] && name=''${exe##*/} || name=$comm
        [[ $name == ai-crash-* || $name == diagnose-crash ]] && continue
        now=$EPOCHSECONDS
        (((now - ''${last_notified[$name]:-0}) < dedupe_seconds)) && continue
        announce "$name" "$pid" "$exe" "$signal" && last_notified[$name]=$now
      done
  '';

  toggle-crash-capture = pkgs.writeShellScriptBin "toggle-crash-capture" ''
    set -euo pipefail
    state=${stateDir}/capture-off
    if [[ -e "$state" ]]; then
      rm "$state"
      systemctl --user start ai-crash-watch.service
      ${pkgs.libnotify}/bin/notify-send "Crash capture enabled"
    else
      mkdir -p "$(dirname "$state")"
      : > "$state"
      systemctl --user stop ai-crash-watch.service
      ${pkgs.libnotify}/bin/notify-send "Crash capture disabled"
    fi
  '';
in {
  options.modules.ai.crash = {
    enable = lib.mkEnableOption "AI crash diagnosis notifications";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [diagnose-crash toggle-crash-capture];

    systemd.user.services.ai-crash-watch = {
      Unit = {
        Description = "Announce process crashes and offer an AI diagnosis";
        After = ["graphical-session.target"];
        PartOf = ["graphical-session.target"];
        ConditionEnvironment = "WAYLAND_DISPLAY";
        ConditionPathExists = "!${stateDir}/capture-off";
      };
      Service = {
        ExecStart = "${crash-watch}/bin/ai-crash-watch";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    modules.ai.skills.diagnose-crash = skill;
  };
}
