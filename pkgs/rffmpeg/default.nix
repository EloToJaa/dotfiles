{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  python3,
  openssh,
}: let
  pythonEnv = python3.withPackages (ps: [
    ps.click
    ps.pyyaml
  ]);
in
  stdenvNoCC.mkDerivation {
    pname = "rffmpeg";
    version = "0-unstable-2025-11-03";

    src = fetchFromGitHub {
      owner = "joshuaboniface";
      repo = "rffmpeg";
      rev = "f54ac843c7c8a157562e7ce37aaebbc5cb41354e";
      hash = "sha256-UI//X2L6sGWVllfNrRzHrlF4yG+83eldXYVBMrgQqiM=";
    };

    dontBuild = true;

    # Patch the shebang directly instead of using a shell wrapper so invoking
    # the ffmpeg/ffprobe symlinks preserves the symlink name in sys.argv[0].
    postPatch = ''
      substituteInPlace rffmpeg \
        --replace-fail '#!/usr/bin/env python3' '#!${lib.getExe pythonEnv}' \
        --replace-fail \
          'config["ssh_command"] = config_commands.get("ssh", "/usr/bin/ssh")' \
          'config["ssh_command"] = config_commands.get("ssh", "${lib.getExe' openssh "ssh"}")' \
        --replace-fail \
          $'        if not target_hostname or target_hostname == "localhost":\n            ret = run_local_ffmpeg(config, None, ffmpeg_args)' \
          $'        if not target_hostname or target_hostname in ["localhost", "127.0.0.1"]:\n            ret = run_local_ffmpeg(config, target_hid, ffmpeg_args)' \
        --replace-fail \
          '    cmd_name = all_args[0]' \
          '    cmd_name = os.path.basename(all_args[0])'
    '';

    installPhase = ''
      runHook preInstall

      install -Dm755 rffmpeg $out/bin/rffmpeg
      ln -s rffmpeg $out/bin/ffmpeg
      ln -s rffmpeg $out/bin/ffprobe
      install -Dm644 rffmpeg.yml.sample $out/share/rffmpeg/rffmpeg.yml.sample

      runHook postInstall
    '';

    meta = {
      description = "Remote FFmpeg wrapper used to execute FFmpeg commands on a remote server via SSH";
      homepage = "https://github.com/joshuaboniface/rffmpeg";
      license = lib.licenses.gpl3Plus;
      mainProgram = "rffmpeg";
      platforms = lib.platforms.unix;
    };
  }
