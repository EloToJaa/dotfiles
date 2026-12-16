{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "pi-agent-extensions";
  version = "0-unstable-2026-12-15";

  src = fetchFromGitHub {
    owner = "rytswd";
    repo = "pi-agent-extensions";
    rev = "86a272f3652211ab8bd31f447b5614849223386c";
    hash = "sha256-kshnUaZR9SJZCDlkzsVuIVmHGpOAXD463+wPwOsRR+Q=";
  };

  postPatch = ''
    find . -name '*.ts' -type f -print0 | while IFS= read -r -d $'\0' file; do
      substituteInPlace "$file" \
        --replace-warn '@mariozechner/pi-agent-core' '@earendil-works/pi-agent-core' \
        --replace-warn '@mariozechner/pi-ai' '@earendil-works/pi-ai' \
        --replace-warn '@mariozechner/pi-coding-agent' '@earendil-works/pi-coding-agent' \
        --replace-warn '@mariozechner/pi-tui' '@earendil-works/pi-tui' \
        --replace-warn '@mariozechner/jiti' 'jiti' \
        --replace-warn '@sinclair/typebox' 'typebox'
    done
  '';

  buildPhase = ''
    mkdir $out
    cp -r ./* $out
  '';

  meta = with lib; {
    description = "Pi agent extensions";
    homepage = "https://github.com/rytswd/pi-agent-extensions";
    license = licenses.mit;
    maintainers = [];
    platforms = platforms.all;
  };
}
