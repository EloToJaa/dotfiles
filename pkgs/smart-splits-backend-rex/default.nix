{
  lib,
  fetchFromGitHub,
  vimPlugins,
  vimUtils,
}:
vimUtils.buildVimPlugin {
  pname = "smart-splits-backend-rex";
  version = "0.0.4-unstable-2026-11-25";

  src = fetchFromGitHub {
    owner = "rawnly";
    repo = "smart-splits-backend-rex";
    rev = "13950be0566162a54d8e5225dadf6de2399e2ea4";
    hash = "sha256-KgASAyevidE9TTMMjnynQlVen79GS6DCZ1UijrhhWi8=";
  };

  dependencies = [vimPlugins.smart-splits-nvim];

  meta = {
    description = "smart-splits.nvim backend for the Rex terminal multiplexer";
    homepage = "https://github.com/rawnly/smart-splits-backend-rex";
    license = lib.licenses.mit;
    maintainers = [];
    platforms = lib.platforms.all;
  };
}
