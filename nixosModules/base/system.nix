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
  # clan-core and srvos add htop to systemPackages
  options.environment.systemPackages = lib.mkOption {
    apply = packages:
      if cfg.enable
      then builtins.filter (p: lib.getName p != "htop") packages
      else packages;
  };

  config = lib.mkIf cfg.enable {
    nixpkgs.flake.source = lib.mkForce inputs.nixpkgs-unstable.outPath;
    nix = {
      settings = {
        auto-optimise-store = true;
        experimental-features = ["nix-command" "flakes"];
        substituters =
          [
            "https://nix-community.cachix.org"
            "https://nix-gaming.cachix.org"
            "https://yazi.cachix.org"
            "https://cache.numtide.com"
          ]
          ++ lib.optional useHarmonia "https://cache.worker.elotoja.com";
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
