{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule (finalAttrs: {
  pname = "truenas-mcp";
  version = "1.0.2";

  src = fetchFromGitHub {
    owner = "truenas";
    repo = "truenas-mcp";
    tag = "v${finalAttrs.version}";
    hash = "sha256-nHCjgoIcY2BanTnJUZ3jPF0dZmEJw79M9ihQDLvCcVQ=";
  };

  vendorHash = "sha256-MT2ExeKXklD1A0OsPoH3e9we3A8OY7i9UzB0wDhCBIE=";

  subPackages = ["cmd/truenas-mcp"];

  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-X main.Version=${finalAttrs.version}"
  ];

  meta = {
    description = "MCP server for TrueNAS";
    homepage = "https://github.com/truenas/truenas-mcp";
    changelog = "https://github.com/truenas/truenas-mcp/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Only;
    mainProgram = "truenas-mcp";
    platforms = lib.platforms.linux;
  };
})
