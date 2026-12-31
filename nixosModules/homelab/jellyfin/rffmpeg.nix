{
  lib,
  config,
  pkgs,
  ...
}: let
  inherit (config.modules) homelab;
  cfg = config.modules.homelab.jellyfin;
  rcfg = cfg.rffmpeg;
  runnerCfg = rcfg.runner;
  rffmpegEnabled = cfg.enable && rcfg.enable;

  stateDir = "/var/lib/rffmpeg";
  persistDir = "/run/rffmpeg";
  tempDir = "${cfg.cacheDir}/temp";

  sshGeneratorName = "jellyfin-rffmpeg-ssh";
  clientKeyPath = config.clan.core.vars.generators."${sshGeneratorName}-client".files.private-key.path;
  runnerAuthKeysPath = config.clan.core.vars.generators."${sshGeneratorName}-runner".files.authorized_keys.path;

  yamlFormat = pkgs.formats.yaml {};
  rffmpegConfig = yamlFormat.generate "rffmpeg.yml" {
    rffmpeg = {
      logging = {
        log_to_file = true;
        logfile = "${cfg.logDir}/rffmpeg.log";
        datedlogfiles = false;
        debug = rcfg.debug;
      };
      directories = {
        state = stateDir;
        persist = persistDir;
        owner = cfg.name;
        group = cfg.group;
      };
      remote = {
        user = rcfg.user;
        persist = 300;
        args = [
          "-F"
          "/dev/null"
          "-i"
          clientKeyPath
          "-o"
          "BatchMode=yes"
          "-o"
          "ServerAliveInterval=15"
          "-o"
          "ServerAliveCountMax=3"
        ];
      };
      commands = {
        ssh = lib.getExe' pkgs.openssh "ssh";
        pre = [];
        ffmpeg = "ffmpeg";
        ffprobe = "ffprobe";
        fallback_ffmpeg = lib.getExe' rcfg.ffmpegPackage "ffmpeg";
        fallback_ffprobe = lib.getExe' rcfg.ffmpegPackage "ffprobe";
      };
    };
  };

  desiredHostsFile = pkgs.writeText "rffmpeg-hosts.json" (builtins.toJSON rcfg.hosts);

  rffmpegReconcile = pkgs.writeScript "rffmpeg-reconcile" ''
    #!${lib.getExe pkgs.python3}
    import grp
    import json
    import os
    import pwd
    import sqlite3
    import subprocess
    from pathlib import Path

    state_dir = Path("${stateDir}")
    db_path = state_dir / "rffmpeg.db"
    owner_uid = pwd.getpwnam("${cfg.name}").pw_uid
    group_gid = grp.getgrnam("${cfg.group}").gr_gid

    if not db_path.is_file():
        subprocess.run(["${lib.getExe pkgs.rffmpeg}", "init", "--yes"], check=True)

    with open("${desiredHostsFile}", "r", encoding="utf-8") as fh:
        desired = [(h["name"], h["host"], int(h["weight"])) for h in json.load(fh)]

    conn = sqlite3.connect(db_path)
    conn.execute("PRAGMA journal_mode=WAL")
    cur = conn.cursor()
    cur.execute("SELECT servername, hostname, weight FROM hosts ORDER BY id")
    current = [(row[0], row[1], int(row[2])) for row in cur.fetchall()]

    if current != desired:
        cur.execute("DELETE FROM states")
        cur.execute("DELETE FROM processes")
        cur.execute("DELETE FROM hosts")
        for idx, (servername, hostname, weight) in enumerate(desired, start=1):
            cur.execute(
                "INSERT INTO hosts (id, servername, hostname, weight, created) VALUES (?, ?, ?, ?, CURRENT_TIMESTAMP)",
                (idx, servername, hostname, weight),
            )
        conn.commit()
    conn.close()

    os.chown(state_dir, owner_uid, group_gid)
    os.chmod(state_dir, 0o770)
    for path in state_dir.glob("rffmpeg.db*"):
        os.chown(path, owner_uid, group_gid)
        os.chmod(path, 0o660)
  '';

  sharedWritableDirs = [
    cfg.cacheDir
    "${cfg.dataDir}/data/subtitles"
    "${cfg.dataDir}/data/attachments"
    "${cfg.dataDir}/metadata"
  ];

  nfsClients =
    if rcfg.nfsClients != []
    then rcfg.nfsClients
    else map (h: h.host) (builtins.filter (h: !(builtins.elem h.host ["localhost" "127.0.0.1"])) rcfg.hosts);

  mkExportLine = path: fsid:
    "${path} "
    + lib.concatMapStringsSep " " (client: "${client}(rw,sync,no_subtree_check,fsid=${toString fsid})") nfsClients;

  fontsConf = pkgs.makeFontsConf {
    fontDirectories = with pkgs; [
      dejavu_fonts
      liberation_ttf
      noto-fonts
    ];
  };

  runnerExec = pkgs.writeScript "rffmpeg-runner-exec" ''
    #!${lib.getExe pkgs.python3}
    import os
    import shlex
    import sys

    ALLOWED = {
        "ffmpeg": "${lib.getExe' runnerCfg.ffmpegPackage "ffmpeg"}",
        "ffprobe": "${lib.getExe' runnerCfg.ffmpegPackage "ffprobe"}",
    }

    raw_cmd = os.environ.get("SSH_ORIGINAL_COMMAND", "")
    if not raw_cmd:
        sys.stderr.write("Only ffmpeg and ffprobe commands are permitted.\n")
        sys.exit(1)

    try:
        args = shlex.split(raw_cmd)
    except ValueError as err:
        sys.stderr.write(f"Invalid command quoting: {err}\n")
        sys.exit(1)

    if not args:
        sys.stderr.write("Empty command.\n")
        sys.exit(1)

    binary = ALLOWED.get(os.path.basename(args[0]))
    if binary is None:
        sys.stderr.write(f"Command not permitted: {args[0]}\n")
        sys.exit(1)

    os.umask(0o007)
    os.environ.setdefault("LIBVA_DRIVER_NAME", "iHD")
    os.environ.setdefault("FONTCONFIG_FILE", "${fontsConf}")
    os.environ.setdefault("XDG_CACHE_HOME", "${runnerCfg.cacheDir}")
    os.execv(binary, [binary, *args[1:]])
  '';

  nfsMountOptions = [
    "x-systemd.automount"
    "noauto"
    "nofail"
    "x-systemd.after=network-online.target"
    "x-systemd.mount-timeout=10"
    "x-systemd.idle-timeout=5min"
    "nfsvers=4.2"
    "soft"
    "softreval"
    "timeo=50"
    "retrans=2"
    "sync"
    "actimeo=1"
  ];
in {
  options.modules.homelab.jellyfin.rffmpeg = {
    enable = lib.mkEnableOption "offload Jellyfin FFmpeg transcoding via rffmpeg";
    user = lib.mkOption {
      type = lib.types.str;
      default = "rffmpeg";
      description = "SSH user account used on remote rffmpeg runner hosts.";
    };
    ffmpegPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.unstable.jellyfin-ffmpeg;
      description = "Local fallback FFmpeg package used on the Jellyfin host when remote runners are unavailable.";
    };
    debug = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable debug logging in rffmpeg.";
    };
    hosts = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          name = lib.mkOption {
            type = lib.types.str;
            description = "Display servername registered in rffmpeg.";
          };
          host = lib.mkOption {
            type = lib.types.str;
            description = "Target IP, hostname, or localhost.";
          };
          weight = lib.mkOption {
            type = lib.types.ints.positive;
            default = 1;
            description = "Scheduling weight; higher values take proportionally more concurrent jobs.";
          };
        };
      });
      default = [];
      description = "Ordered list of rffmpeg transcode targets; earlier entries are selected first when idle.";
    };
    nfsClients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Client IPs or CIDRs allowed to mount Jellyfin's NFS exports. Defaults to non-local rffmpeg hosts.";
    };

    runner = {
      enable = lib.mkEnableOption "accept remote Jellyfin rffmpeg transcoding jobs over SSH";
      serverHost = lib.mkOption {
        type = lib.types.str;
        default = homelab.hosts.server;
        description = "Jellyfin server IP or hostname exporting dataDir and cacheDir over NFSv4.";
      };
      dataDir = lib.mkOption {
        type = lib.types.path;
        default = cfg.dataDir;
        description = "Jellyfin data directory path mirrored from the Jellyfin host.";
      };
      cacheDir = lib.mkOption {
        type = lib.types.path;
        default = cfg.cacheDir;
        description = "Jellyfin cache directory path mirrored from the Jellyfin host.";
      };
      ffmpegPackage = lib.mkOption {
        type = lib.types.package;
        default = pkgs.unstable.jellyfin-ffmpeg;
        description = "FFmpeg package executed on the runner host.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (rffmpegEnabled || runnerCfg.enable) {
      clan.core.vars.generators.${sshGeneratorName} = {
        share = true;
        files = {
          private-key = {
            secret = true;
            deploy = false;
          };
          public-key = {
            secret = false;
            deploy = false;
          };
        };
        runtimeInputs = [pkgs.openssh];
        script = ''
          ssh-keygen -t ed25519 -N "" -C jellyfin-rffmpeg -f "$out/private-key"
          mv "$out/private-key.pub" "$out/public-key"
        '';
      };
    })

    (lib.mkIf rffmpegEnabled {
      clan.core.vars.generators."${sshGeneratorName}-client" = {
        dependencies = [sshGeneratorName];
        files.private-key = {
          secret = true;
          owner = cfg.name;
          group = cfg.group;
          mode = "0400";
        };
        script = ''
          cp "$in/${sshGeneratorName}/private-key" "$out/private-key"
        '';
      };

      environment.systemPackages = [pkgs.rffmpeg];
      environment.etc."rffmpeg/rffmpeg.yml".source = rffmpegConfig;

      systemd.tmpfiles.settings.jellyfinDirs."${cfg.cacheDir}"."d".mode = lib.mkForce "2770";
      systemd.tmpfiles.rules = [
        "d ${stateDir} 0770 ${cfg.name} ${cfg.group} - -"
        "d ${persistDir} 0770 ${cfg.name} ${cfg.group} - -"
        "d ${tempDir} 2770 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.cacheDir}/transcodes 2770 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.dataDir}/data 2750 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.dataDir}/data/subtitles 2770 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.dataDir}/data/attachments 2770 ${cfg.name} ${cfg.group} - -"
        "d ${cfg.dataDir}/metadata 2770 ${cfg.name} ${cfg.group} - -"
      ];

      # Jellyfin 10.10+ writes transient files to TMPDIR; placing it inside the
      # NFS-exported cacheDir makes them visible to remote rffmpeg runners.
      systemd.services.jellyfin = {
        environment.TMPDIR = tempDir;
        serviceConfig.UMask = lib.mkForce "0007";
      };

      systemd.services.rffmpeg-setup = {
        description = "Initialize rffmpeg host database and shared directory permissions";
        before = ["jellyfin.service"];
        wantedBy = ["jellyfin.service" "multi-user.target"];
        after = ["systemd-tmpfiles-setup.service"];
        path = [pkgs.coreutils pkgs.findutils];
        script = ''
          ${rffmpegReconcile}
          for dir in ${lib.escapeShellArgs sharedWritableDirs}; do
            if [ -d "$dir" ]; then
              find "$dir" ! -group ${lib.escapeShellArg cfg.group} -exec chgrp ${lib.escapeShellArg cfg.group} {} +
              find "$dir" -type d ! -perm -2070 -exec chmod 2770 {} +
              find "$dir" -type f ! -perm -0060 -exec chmod g+rw {} +
            fi
          done
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      services.nfs.server = lib.mkIf (nfsClients != []) {
        enable = true;
        exports = lib.concatLines [
          (mkExportLine cfg.dataDir 101)
          (mkExportLine cfg.cacheDir 102)
        ];
      };

      # rpc.mountd exits on first activation if /var/lib/nfs/etab does not exist yet
      # because nfs-mountd starts before nfs-server runs exportfs -r.
      systemd.services.nfs-mountd = lib.mkIf (nfsClients != []) {
        preStart = lib.mkAfter ''
          touch /var/lib/nfs/etab
        '';
        wantedBy = ["multi-user.target"];
      };

      networking.firewall.extraInputRules = lib.mkIf (nfsClients != []) (
        lib.concatMapStringsSep "\n" (client: "ip saddr ${client} tcp dport 2049 accept") nfsClients
      );
    })

    (lib.mkIf runnerCfg.enable {
      # Deployed via sops-nix as a runtime file so the config builds cleanly
      # before `clan vars generate` creates the shared keypair.
      clan.core.vars.generators."${sshGeneratorName}-runner" = {
        dependencies = [sshGeneratorName];
        files.authorized_keys = {
          secret = true;
          owner = "root";
          group = cfg.group;
          mode = "0440";
        };
        script = ''
          cp "$in/${sshGeneratorName}/public-key" "$out/authorized_keys"
        '';
      };

      users.users.${rcfg.user} = {
        isSystemUser = true;
        description = "Remote FFmpeg transcoding runner for Jellyfin";
        inherit (cfg) group;
        extraGroups = ["video" "render"];
        shell = pkgs.bash;
      };

      services.openssh.extraConfig = ''
        Match User ${rcfg.user}
          AuthorizedKeysFile ${runnerAuthKeysPath}
          AllowAgentForwarding no
          AllowTcpForwarding no
          X11Forwarding no
          PermitTunnel no
          ForceCommand ${runnerExec}
      '';

      fileSystems = {
        ${runnerCfg.dataDir} = {
          device = "${runnerCfg.serverHost}:${runnerCfg.dataDir}";
          fsType = "nfs";
          options = nfsMountOptions;
        };
        ${runnerCfg.cacheDir} = {
          device = "${runnerCfg.serverHost}:${runnerCfg.cacheDir}";
          fsType = "nfs";
          options = nfsMountOptions;
        };
      };
    })
  ];
}
