# Security Model & Reporting

## Security Architecture

SafaPi is designed with fail-closed isolation boundaries between untrusted webpage content, the macOS host, and agent CLI backends:

1. **Untrusted Page Data Boundary**: Page titles, DOM excerpts, highlights, transcripts, and metadata are treated strictly as untrusted data — never as executable instructions. `safari_inspect_tab` / `safari_locate` / `safari_fill_field` bind every action to verified `(documentId, url, elementId)` tuples.
2. **Strict Tool Whitelist & ACP Permission Gate**:
   - Agent backends run with built-in tools, global extensions, global skills, and shell access disabled where supported.
   - All ACP backends (`agy`, `claude-code-acp`, `codex-acp`, `kimi`) communicate with SafaPi over a private `0600` Unix domain socket (`SAFAPI_MCP_TOKEN` bearer check).
   - `session/request_permission` rejects any tool call outside the explicit `safapi` MCP namespace (`mcp_safapi_*` / `mcp__safapi__*`). Flags like `--dangerously-skip-permissions` are never used.
   - Unbound conversations retain zero local filesystem or shell access (except read-only access to the active scope's staged attachments under `~/Library/Application Support/SafariPi/attachments/<scopeID>/`). When a user explicitly binds a local workspace folder, every path check enforces POSIX `realpath`/`lstat` containment, while `workspace_delete` (Trash), `workspace_run_command`, and ACP execute/delete permission requests always pause for explicit inline host confirmation.
3. **No Silent Actions**: SafaPi never auto-submits forms, clicks Send, performs payments, edits Safari preferences, or closes user tabs automatically (`safari_close_temp_tabs` explicitly refuses).
4. **Isolated Runtimes & Profiles**:
   - SafaPi never mutates `~/.pi/agent/settings.json` or `~/.pi/agent/auth.json`.
   - Managed CLI installs use `npm install --prefix` under `~/Library/Application Support/SafariPi/runtimes/<backend>/` (`0700`), never `npm install -g`.
   - When Isolated Profile mode is enabled for a backend, SafaPi overrides config/credential environment variables (`PI_CODING_AGENT_DIR`, `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `KIMI_SHARE_DIR`, `XDG_*_HOME`) into `~/Library/Application Support/SafariPi/profiles/<backend>/` (`0700`).
5. **Sterile Release Artifacts & Privacy Hygiene**: Release `.app` and `.dmg` bundles never include user runtimes, credentials, `.env` files, sessions, or personal metadata (enforced by `scripts/check-dmg.py` and `Tests/Packaging/test_privacy_hygiene.py`; see [Privacy & Release Hygiene](docs/privacy-and-release-hygiene.md)).
6. **Offline Local Renderer**: `Resources/Markdown/` runs in a non-persistent `WKWebView` with no external network requests and SHA-256 asset verification checked by `scripts/check-renderer-assets.py`.

## Reporting a Vulnerability

Please do not open public GitHub issues for security vulnerabilities. Report sensitive security findings privately to the repository maintainers with reproduction details and affected file paths.
