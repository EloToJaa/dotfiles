# AI Harnesses and Hub Routing

`modules.ai.hub` (`homeModules/ai/default.nix`) exposes the shared CLIProxyAPI hub URL (`https://hub.server.elotoja.com`) and runtime client key (`cliproxyapi-client/api-key`) for harnesses that route through `nixosModules/homelab/cliproxyapi`.

## Antigravity (`agy`) — Keep Native OAuth

Both the standalone Antigravity CLI (`homeModules/ai/antigravity.nix`) and T3 Code's `antigravity` provider (`homeModules/ai/t3-code/settings.json`) intentionally stay on native Google OAuth (`authMethod = "oauth-personal"`) rather than routing through CLIProxyAPI (`cli-proxy-api --antigravity-login`).

### Research Summary

Verified empirically against the packaged binaries (`antigravity-cli` 1.5.27 and `cli-proxy-api` 8.1.20) and primary documentation/issues:

1. **Custom endpoint feasibility (`agy` and `agy acp`)**
   - `agy` 1.5.27 officially supports custom Gemini-compatible endpoints by setting `"modelProvider": "gemini"` in `~/.gemini/antigravity-cli/settings.json` and exporting `GEMINI_API_KEY` and `GOOGLE_GEMINI_BASE_URL` (root URL without `/v1beta`, confirmed in `agy`'s runtime strings and changelog). `agy acp` honors `settings.json` and supports `gemini-api-key` auth.
   - T3 Code's `antigravity` provider only exposes `authMethod`, `apiKey`, `gcpProject`, `gcpLocation`, `binaryPath`, and `customModels` — it has no `baseUrl` field, and ignores ambient `GEMINI_API_KEY` env vars in favor of its own provider config. Routing T3 Code through the hub would require injecting `GOOGLE_GEMINI_BASE_URL` via the `agy` wrapper while setting `authMethod = "gemini-api-key"` and the hub key in T3's `settings.json`.

2. **Hub endpoint shape and model IDs**
   - `cli-proxy-api` 8.1.20 serves Gemini-native `/v1beta/models/*:generateContent` and `:streamGenerateContent` via `sdk/api/handlers/gemini` and translates requests to Antigravity's upstream `daily-cloudcode-pa.googleapis.com` (`v1internal`) via `internal/translator/antigravity/gemini`.
   - Under `type: "antigravity"`, `cli-proxy-api` 8.1.20 registers thinking-suffixed Gemini 4 IDs (`gemini-4-neon-xhigh`, `gemini-4-carbon-high`, `gemini-4-hydrogen-xhigh`, `gemini-4-argon-high`, plus `claude-opus-5-5-high` and `claude-sonnet-5-5-high`), while bare IDs (`gemini-4-neon`, `gemini-4-carbon`, `gemini-4-hydrogen`) are registered under `gemini`, `google-ultra`, `copilot`, and `devin` providers.
   - Switching `agy` to `modelProvider = "gemini"` (`AUTH_MODE_GEMINI_API_KEY`) restricts local conversations to Gemini Developer API models: Claude models (`claude-sonnet-5-5`, `claude-opus-5-5`) are unavailable in that mode, and `agy` disables OAuth-only features (such as subscription quota/usage tracking).

3. **Conversation logging**
   - Routing through the hub would add raw HTTP request/response logs to `cliproxyapi`'s hourly zstd archive (`cliproxyapi-archive`), but `agy` already persists full local conversation transcripts in `~/.gemini/antigravity-cli/` (standalone) and `~/.t3/userdata/providers/antigravity/<hash>/antigravity-acp/brain/<id>/.system_generated/logs/transcript.jsonl` (under T3 Code).

4. **Known issues, ToS enforcement, and real-world usage**
   - **Account bans (`403 PERMISSION_DENIED` / `TOS_VIOLATION`)**: Google actively runs automated ban waves against accounts whose Antigravity OAuth tokens are extracted and proxied via third-party tools like CLIProxyAPI (`router-for-me/CLIProxyAPI` issues `#1814`, `#1823`, `#7296`, `#7515`, `#7552`, `#7668`). Suspensions are service-scoped to Cloud Code / Antigravity, with a one-time appeal policy; repeat violations permanently disable Antigravity access.
   - **Protocol friction**: Looping `agy -> Gemini v1beta -> CLIProxyAPI -> Antigravity v1internal` introduces lossy double translation (thought-signature sanitization, function-name rewriting, and part normalization) with documented tool-calling and empty-response bugs.
   - **Adoption**: Virtually no real users loop the official `agy` CLI through CLIProxyAPI back to an Antigravity OAuth subscription; `--antigravity-login` is used to feed third-party OpenAI/Claude/Gemini clients, not `agy` itself.

### Recommendation

Keep `agy` and T3 Code's `antigravity` provider on native `oauth-personal` (which is explicitly permitted by Google's policy and preserves Claude models, thinking levels, and quota indicators), and keep `antigravity` excluded from `hub_clients` in `homeModules/vars.nix`. To use multiple Google AI Pro/Ultra subscriptions without CLIProxyAPI, add additional `"driver": "antigravity"` entries under `providerInstances` in T3 Code — each instance gets its own isolated app-data directory and OAuth session while running the official `agy acp` binary directly against Google. Reserve CLIProxyAPI hub routing for harnesses that consume standard OpenAI/Anthropic/Gemini API endpoints cleanly without triggering Antigravity OAuth proxy bans. If centralized logging or shared credentials for Gemini models in `agy` are ever needed in the future, use a paid Gemini Developer API / Vertex AI key behind the hub rather than `--antigravity-login`.

### Sources

- Antigravity CLI docs & authentication: <https://antigravity.google/docs>
- CLIProxyAPI repository: <https://github.com/router-for-me/CLIProxyAPI>
- CLIProxyAPI documentation: <https://help.router-for.me/>
- CLIProxyAPI Antigravity `403 TOS_VIOLATION` ban reports and fixes:
  - <https://github.com/router-for-me/CLIProxyAPI/issues/7296>
  - <https://github.com/router-for-me/CLIProxyAPI/issues/7515>
  - <https://github.com/router-for-me/CLIProxyAPI/issues/7552>
  - <https://github.com/router-for-me/CLIProxyAPI/issues/7668>
- Community reports on Antigravity OAuth proxy bans and policy clarifications: `r/google_antigravity`, `r/AntigravityGoogle`, and Google AI Developers Forum (`discuss.ai.google.dev`)
