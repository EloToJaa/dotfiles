{
  config,
  host,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  inherit (config.settings) username;
  cfg = config.modules.shared.syncthing;

  peerDeviceIdPath = peer: ../../vars/per-machine/${peer}/syncthing/device-id/value;

  availablePeers =
    builtins.filter (
      peer: peer != host && builtins.pathExists (peerDeviceIdPath peer)
    )
    cfg.peers;

  peerDevices = lib.genAttrs availablePeers (peer: {
    name = peer;
    id = lib.strings.trim (builtins.readFile (peerDeviceIdPath peer));
    addresses = cfg.peerAddresses.${peer} or ["dynamic"];
  });

  devices = peerDevices // cfg.extraDevices;
  allDeviceNames = builtins.attrNames devices;

  folders =
    {
      ardia = {
        id = "ardia";
        label = "Ardia Sync";
        path = "${cfg.dataDir}/ardia";
        devices = allDeviceNames;
      };
    }
    // cfg.extraFolders;

  folderPaths = lib.unique (
    [cfg.dataDir]
    ++ map (folder: folder.path) (lib.attrValues folders)
  );

  syncthingVars = config.clan.core.vars.generators.syncthing.files;

  guiCurlArgs = path:
    if lib.hasPrefix "/" cfg.guiAddress
    then "--unix-socket ${lib.escapeShellArg cfg.guiAddress} ${lib.escapeShellArg "http://syncthing.local${path}"}"
    else lib.escapeShellArg "${cfg.guiAddress}${path}";

  saveArdiaDevices = pkgs.writers.writeBash "syncthing-save-ardia-devices" ''
    set -euo pipefail
    umask 0077

    config_xml=${lib.escapeShellArg "${cfg.configDir}/config.xml"}
    out="$RUNTIME_DIRECTORY/ardia-existing-devices.json"

    if [ -f "$config_xml" ]; then
      ids=$(${pkgs.libxml2}/bin/xmllint --xpath '/configuration/folder[@id="ardia"]/device/@id' "$config_xml" 2>/dev/null \
        | ${pkgs.gnugrep}/bin/grep -oE '[A-Z0-9]{7}(-[A-Z0-9]{7}){7}' || true)
    else
      ids=""
    fi

    printf '%s\n' "$ids" | ${pkgs.jq}/bin/jq -R -s 'split("\n") | map(select(length > 0)) | unique' > "$out"
  '';

  restoreArdiaDevices = pkgs.writers.writeBash "syncthing-restore-ardia-devices" ''
    set -euo pipefail
    umask 0077

    saved="$RUNTIME_DIRECTORY/ardia-existing-devices.json"
    [ -s "$saved" ] || exit 0
    if [ "$(${pkgs.jq}/bin/jq 'length' "$saved")" -eq 0 ]; then
      exit 0
    fi

    config_xml=${lib.escapeShellArg "${cfg.configDir}/config.xml"}
    api_key=$(${pkgs.libxml2}/bin/xmllint --xpath 'string(/configuration/gui/apikey)' "$config_xml")
    printf 'X-API-Key: %s\n' "$api_key" > "$RUNTIME_DIRECTORY/preserve-headers"

    st_curl() {
      ${pkgs.curl}/bin/curl -sSLk -H "@$RUNTIME_DIRECTORY/preserve-headers" \
        --retry 30 --retry-delay 1 --retry-all-errors "$@"
    }

    folder_json=$(st_curl ${guiCurlArgs "/rest/config/folders/ardia"})
    devices_json=$(st_curl ${guiCurlArgs "/rest/config/devices"})

    merged_devices=$(${pkgs.jq}/bin/jq -n \
      --argjson folder "$folder_json" \
      --argjson all_devices "$devices_json" \
      --slurpfile saved "$saved" \
      '
        ($all_devices | map(.deviceID)) as $known |
        ($folder.devices | map(.deviceID)) as $current |
        ($saved[0]
          | map(
              select(
                (. as $id | $known | index($id)) != null
                and (. as $id | $current | index($id)) == null
              )
              | { deviceID: . }
            )) as $extra |
        if ($extra | length) > 0 then ($folder.devices + $extra) else empty end
      ')

    if [ -n "$merged_devices" ]; then
      ${pkgs.jq}/bin/jq -n --argjson devices "$merged_devices" '{ devices: $devices }' \
        | st_curl --json @- -X PATCH ${guiCurlArgs "/rest/config/folders/ardia"}
    fi
  '';
in {
  options.modules.shared.syncthing = {
    enable = mkEnableOption "Syncthing file synchronization";
    user = mkOption {
      type = types.str;
      default = username;
      description = "User account running Syncthing.";
    };
    group = mkOption {
      type = types.str;
      default = "users";
      description = "Group running Syncthing.";
    };
    dataDir = mkOption {
      type = types.str;
      default = "/home/${cfg.user}/Sync";
      description = "Base directory for synchronized folders.";
    };
    configDir = mkOption {
      type = types.str;
      default = "/home/${cfg.user}/.config/syncthing";
      description = "Directory for Syncthing configuration, keys, and database.";
    };
    guiAddress = mkOption {
      type = types.str;
      default = "127.0.0.1:8384";
      description = "Listen address for the Syncthing web UI.";
    };
    peers = mkOption {
      type = types.listOf types.str;
      default = [
        "desktop"
        "laptop"
        "thinker"
        "server"
      ];
      description = "Clan machines participating in Syncthing mesh synchronization.";
    };
    peerAddresses = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = {
        server = [
          "tcp://10.11.0.32:22000"
          "tcp://100.120.221.4:22000"
          "dynamic"
        ];
        desktop = [
          "tcp://100.112.233.120:22000"
          "dynamic"
        ];
        laptop = [
          "tcp://100.84.67.19:22000"
          "dynamic"
        ];
        thinker = [
          "tcp://100.122.133.42:22000"
          "dynamic"
        ];
      };
      description = "Address hints for Clan Syncthing peers.";
    };
    extraDevices = mkOption {
      type = types.attrsOf (types.attrsOf types.anything);
      default = {};
      description = "Additional Syncthing devices (for example, mobile devices) shared with managed folders.";
    };
    extraFolders = mkOption {
      type = types.attrsOf (types.attrsOf types.anything);
      default = {};
      description = "Additional Syncthing folder definitions merged alongside the Ardia sync folder.";
    };
  };

  config = mkIf cfg.enable {
    clan.core.vars.generators.syncthing = {
      files = {
        "cert.pem" = {};
        "key.pem" = {};
        device-id = {
          secret = false;
          deploy = false;
        };
      };
      runtimeInputs = [
        pkgs.coreutils
        pkgs.syncthing
      ];
      script = ''
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        syncthing generate --home "$tmp" --no-port-probing
        cp "$tmp/cert.pem" "$out/cert.pem"
        cp "$tmp/key.pem" "$out/key.pem"
        syncthing device-id --home "$tmp" | tr -d '\n' > "$out/device-id"
      '';
    };

    services.syncthing = {
      enable = true;
      inherit (cfg) user group dataDir configDir guiAddress;
      cert = syncthingVars."cert.pem".path;
      key = syncthingVars."key.pem".path;
      openDefaultPorts = true;
      overrideDevices = false;
      overrideFolders = false;
      settings = {
        options = {
          urAccepted = -1;
          relaysEnabled = true;
        };
        inherit devices folders;
      };
    };

    systemd.services.syncthing-init.serviceConfig = {
      ExecStartPre = lib.mkBefore ["${saveArdiaDevices}"];
      ExecStartPost = lib.mkAfter ["${restoreArdiaDevices}"];
    };

    systemd.tmpfiles.rules =
      map (
        dir: "d ${dir} 0750 ${cfg.user} ${cfg.group} - -"
      )
      folderPaths;
  };
}
