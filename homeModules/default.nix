{inputs, ...}: {
  imports = [
    inputs.catppuccin.homeModules.catppuccin
    inputs.nix-index-database.homeModules.nix-index
    inputs.nixvim.homeModules.nixvim
    inputs.zen-browser.homeModules.default

    inputs.noctalia.homeModules.default
    inputs.luciole.homeModules.default
    inputs.umbriel.homeModules.default
    inputs.noctalia-monitors.homeModules.default
    inputs.rex.homeManagerModules.default

    ./ai
    ./cybersec
    ./desktop
    ./dev
    ./gaming
    ./home
  ];
}
