{lib, ...}: {
  options.modules.gaming = {
    enable = lib.mkEnableOption "Enable gaming module";
  };
  imports = [
    ./steam.nix
  ];
}
