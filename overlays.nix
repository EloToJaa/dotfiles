{inputs, ...}: let
  localPackages = final: _prev:
    import ./pkgs/pkgs.nix {
      pkgs = final;
      inherit (inputs) pyproject-build-systems pyproject-nix uv2nix;
      unifi-mcp-src = inputs.unifi-mcp;
      yamtrack-src = inputs.yamtrack;
    };

  modifiedPackages = final: prev: {
    # 26.05's cloud-hypervisor 53.1 is marked insecure (GHSA-v7p5-939x-236r),
    # and the libvirtd module pulls it into virtchd.service unconditionally.
    cloud-hypervisor = final.unstable.cloud-hypervisor;

    # The 26.05 backport of deno 2.9.8 (NixOS/nixpkgs#580339) builds rusty-v8 150 with
    # the release's older gn, which rejects V8's build files, so Hydra has no cached deno.
    deno = final.unstable.deno;

    jellyfin-web = prev.unstable.jellyfin-web.overrideAttrs {
      installPhase = ''
        runHook preInstall

        sed -i "s#</head>#<script src=\"configurationpage?name=skip-intro-button.js\"></script></head>#" dist/index.html

        mkdir -p $out/share
        cp -a dist $out/share/jellyfin-web

        runHook postInstall
      '';
    };
  };

  # When applied, the unstable nixpkgs set (declared in the flake inputs) will
  # be accessible through 'pkgs.unstable'
  unstablePackages = final: _prev: {
    # Build agent packages against unstable even when the host uses stable nixpkgs.
    llm-agents = final.unstable.llm-agents;
    unstable = import inputs.nixpkgs-unstable {
      inherit (final.stdenv.hostPlatform) system;
      config = {
        allowUnfree = true;
        problems.handlers = {
          # gtk2 is marked broken pending removal; omnissa-horizon-client still needs it.
          "gtk+".broken = "warn";
          # flask-wtf 1.3.0 was mistakenly marked broken for wtforms < 3.3.0 in unstable
          # (reverted in NixOS/nixpkgs@e97134b5f1); pgadmin4 depends on it.
          flask-wtf.broken = "warn";
        };
      };
      overlays = [
        inputs.llm-agents.overlays.shared-nixpkgs
        (_final: prev: {
          # Pinned to 1.4.7: 1.4.8 balloons to 20+ GB of RAM within seconds of starting.
          btop = (prev.btop.override {rocmSupport = true;}).overrideAttrs (old: rec {
            version = "1.4.7";
            src = prev.fetchFromGitHub {
              owner = "aristocratos";
              repo = "btop";
              tag = "v${version}";
              hash = "sha256-3gECGBSWcGTYQkUlD4X2zrxZVvH2x2xfh5zdZ2jJbDQ=";
            };
          });

          # cargoSetupHook now forces system libraries
          # (AWS_LC_SYS_USE_SYSTEM), so these packages need them in buildInputs.
          # https://github.com/NixOS/nixpkgs/issues/570938
          rqbit = prev.rqbit.overrideAttrs (old: {
            buildInputs = (old.buildInputs or []) ++ [prev.aws-lc];
          });
          llm-agents = let
            # openssl-sys builds against aws-lc's compat openssl.pc, which only the
            # llm-agents nixpkgs pin ships; use its (cached) build directly.
            inherit (inputs.llm-agents.packages.${prev.stdenv.hostPlatform.system}) codex;
            # Unified Grok Build 2.0 CLI replaces both legacy grok 1.x and cursor-agent.
            # Remove once https://github.com/numtide/llm-agents.nix/pull/13351 lands.
            grok =
              if prev.lib.versionOlder prev.llm-agents.grok.version "2.0.0"
              then let
                version = "2.0.15";
                platformMap = {
                  x86_64-linux = {
                    suffix = "linux-x86_64";
                    hash = "sha256-IP/gzmdkLY4kCS7A5j164MMQjIqvgE+SkGamP1g8988=";
                  };
                  aarch64-linux = {
                    suffix = "linux-aarch64";
                    hash = "sha256-l6si1ET/OjDsesVN1RtS62r4vIZnkSLE1nC+SY79jrc=";
                  };
                  aarch64-darwin = {
                    suffix = "macos-aarch64";
                    hash = "sha256-B/mqC0BIwoh4iPVBm4CL18yBu2cjdyDzIIDKbtVu9BA=";
                  };
                };
                platformInfo = platformMap.${prev.stdenv.hostPlatform.system};
              in
                prev.stdenv.mkDerivation {
                  pname = "grok";
                  inherit version;
                  src = prev.fetchurl {
                    url = "https://storage.googleapis.com/grok-build-public-artifacts/cli/unified/agent-host-${version}-${platformInfo.suffix}";
                    inherit (platformInfo) hash;
                  };
                  dontUnpack = true;
                  dontStrip = true;
                  nativeBuildInputs = [prev.makeWrapper prev.installShellFiles];
                  installPhase = ''
                    runHook preInstall
                    install -Dm755 $src $out/libexec/grok/grok
                    install -d $out/bin
                    for bin in grok agent cursor-agent gork; do
                      makeWrapper $out/libexec/grok/grok "$out/libexec/grok/$bin-launcher" \
                        --argv0 "$bin" \
                        --set GROK_DISABLE_AUTOUPDATER 1
                      ln -s "$out/libexec/grok/$bin-launcher" "$out/bin/$bin"
                    done
                    ${prev.lib.optionalString (prev.stdenv.buildPlatform.canExecute prev.stdenv.hostPlatform) ''
                      HOME=$(mktemp -d)
                      installShellCompletion --cmd grok \
                        --bash <("$out/bin/grok" completions bash) \
                        --fish <("$out/bin/grok" completions fish) \
                        --zsh <("$out/bin/grok" completions zsh)
                    ''}
                    runHook postInstall
                  '';
                  meta =
                    prev.llm-agents.grok.meta
                    // {
                      homepage = "https://grok.com/product/build";
                      changelog = "https://grok.com/product/build/changelog";
                    };
                }
              else prev.llm-agents.grok;
            # The web UI only enables T3 Connect when the Clerk JWT template is baked in
            # alongside the relay URL and publishable key, which the package leaves out.
            # OAuth sign-in returns through t3code:// links; declare the scheme so the
            # browser can hand the callback back to the desktop app.
            t3code-unwrapped = prev.llm-agents.t3code.unwrapped.overrideAttrs (old: {
              env = old.env // {T3CODE_CLERK_JWT_TEMPLATE = "t3-relay";};
              postInstall =
                (old.postInstall or "")
                + ''
                  chmod u+w "$desktop/share/applications/t3code.desktop"
                  echo 'MimeType=x-scheme-handler/t3code;' >> "$desktop/share/applications/t3code.desktop"
                '';
            });
            # Don't bundle every agent CLI; T3 Code finds the installed ones on PATH.
            # Point T3 Connect at nixpkgs' cloudflared so it doesn't download its own.
            t3code =
              (prev.llm-agents.t3code.override {
                inherit t3code-unwrapped;
                providerPackages = [];
              }).overrideAttrs (old: {
                postInstall =
                  (old.postInstall or "")
                  + ''
                    for bin in "$out/bin/t3" "$desktop/bin/t3code-desktop"; do
                      wrapProgram "$bin" \
                        --set-default T3CODE_CLOUDFLARED_PATH ${prev.lib.getExe prev.cloudflared}
                    done
                  '';
              });
          in
            prev.llm-agents
            // {
              inherit codex grok t3code;
              t3code-desktop = prev.llm-agents.t3code-desktop.override {inherit t3code;};
            };

          # With structured attrs, sphinx-hook's "$sphinxBuilders" only expands the first
          # array element, so the man builder never runs. Pass the builders as a string.
        })
      ];
    };
    master = import inputs.nixpkgs-master {
      inherit (final.stdenv.hostPlatform) system;
      config.allowUnfree = true;
    };
  };
in {
  _module.args.overlaysList = [
    inputs.bun2nix.overlays.default
    inputs.helium.overlays.default
    localPackages
    modifiedPackages
    unstablePackages
  ];

  flake.overlays = {
    inherit localPackages modifiedPackages unstablePackages;
    bun2nix = inputs.bun2nix.overlays.default;
    helium = inputs.helium.overlays.default;
  };
}
