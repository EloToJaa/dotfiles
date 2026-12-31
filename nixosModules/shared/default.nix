{lib, ...}: {
  imports = [
    ./btrfs.nix
    ./btop.nix
    ./catppuccin.nix
    ./containers.nix
    ./cpu
    ./graphics
    ./index.nix
    ./nfs.nix
    ./nh.nix
    ./nix-builder.nix
    ./syncthing.nix
  ];
}
