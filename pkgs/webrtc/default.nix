{
  buildHomeAssistantComponent,
  fetchFromGitHub,
  go2rtc,
  lib,
}:
buildHomeAssistantComponent (finalAttrs: {
  owner = "AlexxIT";
  domain = "webrtc";
  version = "3.7.1";

  src = fetchFromGitHub {
    owner = finalAttrs.owner;
    repo = "WebRTC";
    tag = "v${finalAttrs.version}";
    hash = "sha256-O7bRCfRq8ox3qEOOcgE+1+oeo7N7T72VndzYgxgKVBU=";
  };

  postPatch = ''
    substituteInPlace custom_components/webrtc/utils.py \
      --replace-fail \
        "def validate_binary(hass: HomeAssistant) -> Optional[str]:" \
        $'def validate_binary(hass: HomeAssistant) -> Optional[str]:\n    return "${lib.getExe go2rtc}"'
  '';

  meta = {
    description = "Home Assistant WebRTC camera integration";
    homepage = "https://github.com/AlexxIT/WebRTC";
    license = lib.licenses.mit;
  };
})
