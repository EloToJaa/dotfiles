{
  pkgs,
  pyproject-build-systems,
  pyproject-nix,
  uv2nix,
  unifi-mcp-src,
  yamtrack-src,
  ...
}:
(import ./ai {inherit pkgs;})
// (import ./yazi {inherit pkgs;})
// {
  cleanuparr = pkgs.callPackage ./cleanuparr {};
  computer-use-linux = pkgs.unstable.callPackage ./computer-use-linux {};
  energa-my-meter = pkgs.unstable.callPackage ./energa-my-meter {};
  excaliself = pkgs.callPackage ./excaliself {};
  rffmpeg = pkgs.callPackage ./rffmpeg {};
  sesh = pkgs.unstable.callPackage ./sesh {};
  smart-splits-backend-tmux = pkgs.unstable.callPackage ./smart-splits-backend-tmux {};
  stack-in-card = pkgs.callPackage ./stack-in-card {};
  streamystats = pkgs.callPackage ./streamystats {};
  tapo-control = pkgs.unstable.callPackage ./tapo-control {};
  tmux-smart-splits = pkgs.callPackage ./tmux-smart-splits {};
  truenas-mcp = pkgs.master.callPackage ./truenas-mcp {};
  unifi-network-mcp = pkgs.callPackage ./unifi-network-mcp {
    inherit pyproject-build-systems pyproject-nix uv2nix unifi-mcp-src;
  };
  dreame-vacuum = pkgs.unstable.callPackage ./dreame-vacuum {};
  vicelauncher = pkgs.unstable.callPackage ./vicelauncher {};
  zsh-auto-notify = pkgs.callPackage ./zsh-auto-notify {};
  webrtc = pkgs.unstable.callPackage ./webrtc {};
  webrtc-camera = pkgs.callPackage ./webrtc-camera {};
  yamtrack = pkgs.callPackage ./yamtrack {
    inherit pyproject-build-systems pyproject-nix uv2nix yamtrack-src;
  };
}
