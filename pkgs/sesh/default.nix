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
  version = "2.38.0";
  __structuredAttrs = true;

  nativeBuildInputs = [
    go-mockery
    writableTmpDirAsHomeHook
  ];

  src = fetchFromGitHub {
    owner = "joshmedeski";
    repo = "sesh";
    tag = "v${finalAttrs.version}";
    hash = "sha256-mcZzY8fTAAZvb7v3Z6Qj5gmK5KLWLZfykTp1tM/KEMg=";
  };

  overrideModAttrs = _: {
    preBuild = "";
  };

  preBuild = ''
    mockery
  '';

  vendorHash = "sha256-l7q2N97OYcb8ycUzyt2R40Tg6DXE1SQwjydUOlOgRZo=";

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
