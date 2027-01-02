{
  lib,
  rustPlatform,
  fetchFromGitHub,
  copyDesktopItems,
  makeDesktopItem,
  makeWrapper,
  pkg-config,
  dbus,
  fontconfig,
  freetype,
  grim,
  libglvnd,
  libnotify,
  libx11,
  libxcb,
  libxkbcommon,
  vulkan-loader,
  wayland,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "vicelauncher";
  version = "3.1.5";

  src = fetchFromGitHub {
    owner = "LuckyHead11";
    repo = "ViceLauncher";
    tag = "v${finalAttrs.version}";
    hash = "sha256-+VmoFxKquKVSiWWX1qDjIS/8sxoGq85CaVq4MrxH7VE=";
  };

  cargoRoot = "rust";
  buildAndTestSubdir = "rust";
  cargoHash = "sha256-B70LkxMWUaf8SSmmgV/+i7FvZhhFE+eBXputQXniNw8=";
  cargoBuildFlags = [
    "-p"
    "vicelauncher"
  ];

  # Upstream release profile enables fat LTO with codegen-units = 1; thin LTO cuts build time dramatically.
  env = {
    CARGO_PROFILE_RELEASE_LTO = "thin";
    CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
  };

  # Unit tests are replaced by `--selftest` in installCheckPhase; release-profile test links are slow.
  doCheck = false;

  nativeBuildInputs = [
    copyDesktopItems
    makeWrapper
    pkg-config
  ];

  buildInputs = [
    dbus
    fontconfig
    freetype
    libglvnd
    libx11
    libxcb
    libxkbcommon
    vulkan-loader
    wayland
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "io.github.luckyhead11.ViceLauncher";
      desktopName = "ViceLauncher";
      genericName = "GTA VI port launcher";
      comment = "Install and run the public GTA VI PC port projects, with Proton for Windows builds";
      exec = "vicelauncher";
      icon = "io.github.luckyhead11.ViceLauncher";
      categories = ["Game"];
      keywords = [
        "GTA"
        "Proton"
        "Wine"
        "launcher"
      ];
      startupNotify = true;
      startupWMClass = "io.github.luckyhead11.ViceLauncher";
    })
  ];

  postInstall = ''
    app_dir=$out/share/vicelauncher
    mkdir -p "$app_dir/Data" "$app_dir/Recipes"
    mv "$out/bin/vicelauncher" "$app_dir/vicelauncher"
    cp -a runners.json game-builds.json src/logo.png src/logo-christmas.png "$app_dir/"
    cp -a Data/. "$app_dir/Data/"
    cp -a Recipes/*.json "$app_dir/Recipes/"
    printf '%s\n' "${finalAttrs.version}" > "$app_dir/VERSION"

    install -Dm644 src/logo.png \
      "$out/share/icons/hicolor/256x256/apps/io.github.luckyhead11.ViceLauncher.png"
  '';

  postFixup = ''
    patchelf "$out/share/vicelauncher/vicelauncher" \
      --add-rpath "${lib.makeLibraryPath [libglvnd vulkan-loader wayland libxkbcommon libxcb libx11]}"

    makeWrapper "$out/share/vicelauncher/vicelauncher" "$out/bin/vicelauncher" \
      --suffix PATH : "${lib.makeBinPath [grim libnotify]}"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test "$("$out/bin/vicelauncher" --version)" = "ViceLauncher ${finalAttrs.version}"
    XDG_DATA_HOME="$(mktemp -d)" "$out/bin/vicelauncher" --selftest
    runHook postInstallCheck
  '';

  meta = {
    description = "Launcher for the public GTA VI PC port projects";
    homepage = "https://github.com/LuckyHead11/ViceLauncher";
    changelog = "https://github.com/LuckyHead11/ViceLauncher/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "vicelauncher";
    platforms = ["x86_64-linux"];
  };
})
