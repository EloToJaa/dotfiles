{lib, ...}: {
  options.modules.home = {
    enable = lib.mkEnableOption "Enable home module";
  };
  imports = [
    ./accounts
    ./git # version control
    ./oh-my-posh # shell prompt
    ./rex # rex terminal multiplexer
    ./tmux
    ./yazi
    ./zsh # shell
    ./aliases.nix # shell aliases
    ./bat.nix # better cat command
    ./btop.nix # resouces monitor
    ./catppuccin.nix
    ./fastfetch.nix # fetch tool
    ./direnv.nix # per-project env manager
    ./fzf.nix # fuzzy finder
    ./index.nix
    ./nerdfonts.nix # fonts
    ./nix.nix # nix
    ./packages.nix # other packages
    ./shell.nix # shell programs
    ./ssh.nix # ssh client keys
    ./tldr.nix # tldr
    ./variables.nix # environment variables
  ];
}
