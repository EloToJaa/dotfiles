{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchPnpmDeps,
  makeWrapper,
  nodejs_22,
  pnpm,
  pnpmConfigHook,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "excaliself";
  version = "0.24.0";

  src = fetchFromGitHub {
    owner = "maciekzygmunt";
    repo = "excaliself";
    tag = "v${finalAttrs.version}";
    hash = "sha256-TB6I2eFL/ZLfYWzDKqtEbU6QEpGQyG0I85XBfyfAg68=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    inherit pnpm;
    fetcherVersion = 5;
    hash = "sha256-JvpM26+iQxpT77poYyuVNKgE2GE9TKb83++AOOkxEuQ=";
  };

  nativeBuildInputs = [
    makeWrapper
    nodejs_22
    pnpm
    pnpmConfigHook
  ];

  buildPhase = ''
    runHook preBuild

    NODE_OPTIONS=--max-old-space-size=4096 pnpm build

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    app_dir=$out/lib/excaliself
    mkdir -p $out/bin $app_dir/node_modules/@electric-sql $app_dir/node_modules/@resvg

    cp -R .output $app_dir/.output
    cp -R drizzle $app_dir/drizzle
    cp -RL node_modules/@electric-sql/pglite $app_dir/node_modules/@electric-sql/pglite
    cp -RL node_modules/@resvg/resvg-wasm $app_dir/node_modules/@resvg/resvg-wasm
    cp -RL node_modules/wawoff2 $app_dir/node_modules/wawoff2

    makeWrapper ${lib.getExe nodejs_22} $out/bin/excaliself \
      --chdir $app_dir \
      --set-default NODE_ENV production \
      --add-flags .output/server/index.mjs

    runHook postInstall
  '';

  meta = {
    description = "Self-hosted Excalidraw workspace with spaces, folders, real-time collaboration, and MCP support";
    homepage = "https://github.com/maciekzygmunt/excaliself";
    changelog = "https://github.com/maciekzygmunt/excaliself/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "excaliself";
    platforms = lib.platforms.linux;
  };
})
