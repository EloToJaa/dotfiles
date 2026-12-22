{
  lib,
  fetchFromGitHub,
  buildGo126Module,
  go-mockery,
  versionCheckHook,
  writableTmpDirAsHomeHook,
}:
# go-mockery 3.8.0 cannot read Go 1.27 export data; sesh targets Go 1.26
buildGo126Module (finalAttrs: {
  pname = "sesh";
  version = "2.39.0";
  __structuredAttrs = true;

  nativeBuildInputs = [
    go-mockery
    writableTmpDirAsHomeHook
  ];

  src = fetchFromGitHub {
    owner = "joshmedeski";
    repo = "sesh";
    tag = "v${finalAttrs.version}";
    hash = "sha256-GOarTdIel5txY0+1Bu2Pjq9SX+DiwMIOM/Yf6/qBan8=";
  };

  overrideModAttrs = _: {
    preBuild = "";
  };

  preBuild = ''
    mockery
  '';

  vendorHash = "sha256-q0Epbh69ASkV/KJSKoKzvbUL27OK36YXEuBUPpnB4Eo=";

  ldflags = [
    "-s"
    "-w"
    "-X main.version=${finalAttrs.version}"
  ];

  nativeInstallCheckInputs = [versionCheckHook];
  versionCheckKeepEnvironment = ["HOME"];
  doInstallCheck = true;

  meta = {
    description = "Smart session manager for the terminal";
    homepage = "https://github.com/joshmedeski/sesh";
    changelog = "https://github.com/joshmedeski/sesh/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "sesh";
  };
})
