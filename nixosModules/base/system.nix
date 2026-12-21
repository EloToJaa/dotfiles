{
  pkgs,
  inputs,
  outputs,
  lib,
  config,
  ...
}: let
  inherit (config.settings) username timezone locale stateVersion;
  cfg = config.modules.base;
  # the machine serving the cache doesn't need to substitute from itself
  useHarmonia = !config.modules.homelab.harmonia.enable;
in {
  # clan-core adds htop to systemPackages
  options.environment.systemPackages = lib.mkOption {
    apply = packages:
      if cfg.enable
      then builtins.filter (p: lib.getName p != "htop") packages
      else packages;
  };

  config = lib.mkIf cfg.enable {
    nixpkgs.flake.source = lib.mkForce inputs.nixpkgs-unstable.outPath;
    nix = {
      channel.enable = lib.mkDefault false;
      daemonCPUSchedPolicy = lib.mkDefault "batch";
      daemonIOSchedClass = lib.mkDefault "idle";
      daemonIOSchedPriority = lib.mkDefault 7;
      settings = {
        auto-optimise-store = true;
        builders-use-substitutes = true;
        connect-timeout = lib.mkDefault 5;
        experimental-features = ["nix-command" "flakes"];
        fallback = true;
        max-free = lib.mkDefault (3000 * 1024 * 1024);
        min-free = lib.mkDefault (512 * 1024 * 1024);
        substituters =
          [
            "https://nix-community.cachix.org"
            "https://nix-gaming.cachix.org"
            "https://yazi.cachix.org"
            "https://cache.numtide.com"
          ]
          ++ lib.optional useHarmonia "https://cache.worker.elotoja.com?priority=10";
        trusted-public-keys =
          [
            "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
            "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
            "yazi.cachix.org-1:Dcdz63NZKfvUCbDGngQDAZq6kOroIrFoyO064uvLh8k="
            "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
          ]
          # public half of worker's harmonia-signing-key clan var
          ++ lib.optional useHarmonia "cache.worker.elotoja.com-1:/j0avO/0fPyVfujJ7ztFCccoBY+jPorCrtGfsmyZNeg=";
        trusted-users = [username];
      };
    };

    systemd.services = {
      nix-gc.serviceConfig = {
        CPUSchedulingPolicy = "batch";
        IOSchedulingClass = "idle";
        IOSchedulingPriority = 7;
      };
      nix-daemon.serviceConfig.OOMScoreAdjust = lib.mkDefault 250;
    };

    boot.tmp.cleanOnBoot = lib.mkDefault true;

    system.preSwitchChecks = {
      detectHostnameChange = lib.mkIf (config.networking.hostName != "") ''
        detectHostnameChange() {
          local actual
          actual="$(< /proc/sys/kernel/hostname)"

          if [[ ! -e /run/booted-system || "$actual" == "nixos-installer" ]]; then
            return
          fi

          local desired="${config.networking.hostName}"

          if [[ "$actual" = "$desired" || "''${EXPECTED_HOSTNAME:-}" = "$desired" ]]; then
            return
          fi

          echo "WARNING: machine hostname change detected from '$actual' to '$desired'" >&2
          echo >&2
          echo "Are you deploying on the right host?" >&2
          echo >&2
          echo "Type YES to continue:" >&2
          read -r reply
          if [[ $reply != YES ]]; then
            echo "aborting"
            exit 1
          fi
        }
        detectHostnameChange
      '';

      update-diff = let
        diffCmd =
          if lib.versionAtLeast (pkgs.dix.version or "0") "3.0.0"
          then "${lib.getExe pkgs.dix} diff"
          else if lib.versionAtLeast (pkgs.dix.version or "0") "1.4.2"
          then "${lib.getExe pkgs.dix} --force-correctness"
          else "${pkgs.nvd}/bin/nvd --nix-bin-dir=${config.nix.package}/bin diff";
      in ''
        incoming="''${1-}"
        if [[ -e /run/current-system && -e "''${incoming-}" ]]; then
          echo "--- diff to current-system"
          ${diffCmd} /run/current-system "''${incoming-}"
          echo "---"
        fi
      '';
    };

    environment.systemPackages = with pkgs.unstable; [
      wget
      neovim
    ];

    time.timeZone = timezone;
    i18n.defaultLocale = locale;
    system.stateVersion = stateVersion;

    nixpkgs = {
      overlays = [
        inputs.nur.overlays.default
        outputs.overlays.bun2nix
        outputs.overlays.helium
        outputs.overlays.unstablePackages
        outputs.overlays.modifiedPackages
        outputs.overlays.localPackages
      ];
      config = {
        allowUnfree = true;
      };
    };
  };
}
