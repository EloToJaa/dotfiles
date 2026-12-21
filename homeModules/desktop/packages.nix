{
  pkgs,
  lib,
  config,
  ...
}: let
  cfg = config.modules.desktop;
in {
  config = lib.mkIf cfg.enable {
    home.packages =
      (with pkgs; [
        pamixer # pulseaudio command line mixer
        playerctl # controller for media players
        poweralertd
        xdg-utils
      ])
      ++ (with pkgs.unstable; [
        # google-chrome
        # 26.05's 2.0.0 registers nativeshell on web.userScripts instead of
        # web.profile.userScripts, dropping NativeShell/mpv across the startup
        # qrc:// -> server navigation on Qt 6.11 (jellyfin/jellyfin-desktop#1236).
        jellyfin-desktop
        mpv # video player
        pavucontrol # pulseaudio volume controle (GUI)
        qalculate-gtk # calculator
        qview # minimal image viewer
        udiskie

        # libreoffice
        obs-studio
        rqbit # qbittorrent
        # rustdesk-flutter
        # mqtt-explorer
        # opencloud-desktop
        # zoom-us
        # upscayl

        # nocturne # navidrome client
        # newsflash # rss reader
        # zenity # gnome dialog
        # vaults # store sensitive files

        # wf-recorder # record screen
        # woomer # zoomer for wayland
        tesseract # ocr
        zbar # QR code decoding
      ]);
  };
}
