{lib, ...}: {
  options.modules.gaming = {
    enable = lib.mkEnableOption "Enable gaming module";
  };
  imports = [
    ./pengvin.nix
    ./prismlauncher.nix
    ./vicelauncher.nix
  ];
}
