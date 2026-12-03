# SafaPi

**An AI companion sidebar that docks directly to Safari on macOS — one clean native frontend, connected to the coding/agent CLI you already use.**

[Homepage](https://dull-bird.github.io/safapi/) · [English](README.md) · [简体中文](README.zh-CN.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md)

---

## Why SafaPi

- **Plugin-free by default**: Communicates with Safari over native Apple Events and Accessibility APIs. No `.appex` extension required, no Safari container popups, no App Group entitlement needed for default builds.
- **Multi-backend architecture with managed isolation**: One unified macOS sidebar works across **AGY (Antigravity)**, **Pi**, **Claude Code**, **Codex**, and **Kimi CLI** — switch backends and models directly from the top bar. For each backend, choose between:
  - **System CLI / Managed Isolated Install / Custom Path**: Reuse your existing terminal CLI, or one-click install an isolated copy via `npm --prefix` into `~/Library/Application Support/SafariPi/runtimes/<backend>/` (requires Node.js 20+ on `PATH`; never runs `npm -g`).
  - **Shared Read-Only vs. Fully Isolated Config Profile**: Reuse existing terminal logins read-only without modifying global configs, or isolate backend credentials & caches completely into `~/Library/Application Support/SafariPi/profiles/<backend>/`.
- **Native reading & page tools**:
  - Automatic tab & Safari native Tab Group scoping (each group / standalone conversation keeps an isolated session).
  - Non-intrusive webpage selection pill (`π 加入 SafaPi`) using document coordinates and native 120Hz scrolling.
  - Local read-only page highlights (`画重点`) via CSS Custom Highlight API + isolated Shadow DOM tooltips.
  - Verifiable paragraph citations (`safari_inspect_tab` + `safari_locate`), local-only video AI danmaku, and draft-only field filling (never auto-submits).
- **Local markdown & math rendering**: Bundled offline `marked` + `KaTeX` + 20 WOFF2 fonts with SHA-256 asset verification, cross-message text selection, right-edge turn navigation rail, and Copy / Quote / Collapse on both user and assistant messages.

## Supported Agent Backends

| Backend | Protocol | CLI Executables Detected | Default Behavior |
| --- | --- | --- | --- |
| **AGY (Antigravity)** *(default)* | ACP + Private Safari MCP | `agy` | Defaults to `antigravity/gemini-4-neon` (`high`) |
| **Pi** | Isolated Pi RPC Runtime | `pi` | Uses your configured Pi default model |
| **Claude Code** | ACP + Private Safari MCP | `claude-code-acp`, `claude-agent-acp` | Uses backend default |
| **Codex** | ACP + Private Safari MCP | `codex-acp` | Uses backend default |
| **Kimi CLI** | ACP + Private Safari MCP | `kimi` | Uses backend default |

## What SafaPi Doesn't Do

- **Never** passes `--dangerously-skip-permissions` to ACP subprocesses. Tool execution passes through a strict JSON-RPC `session/request_permission` gate allowing only SafaPi's scoped `safapi` MCP tools (`mcp_safapi_*` / `mcp__safapi__*`).
- **Never** gives the model shell access, arbitrary filesystem writes, or arbitrary JavaScript injection outside bounded, audited page operations.
- **Never** auto-submits forms, clicks Send on emails, initiates payments, or auto-closes personal browser tabs.
- **Never** mutates your global `~/.pi/agent/settings.json` or `~/.pi/agent/auth.json`.
- **Never** loads untrusted global or workspace extensions inside the Safari session.

## Requirements

- macOS 14.0+ (Apple Silicon / Universal build)
- Xcode / Swift 6 toolchain (`swift build`, `swift test`)
- Node.js 20+ (22 LTS recommended)
- At least one supported AI backend CLI installed on your `PATH` (e.g. `agy`, `pi`, `claude-code-acp`, `codex-acp`, or `kimi`)
- Optional public web search tools (`web_search` / `web_read`): set `EXA_API_KEY` and/or `BRAVE_API_KEY` (or `SAFAPI_SEARCH_HELPER`)

## Quick Start

```bash
git clone https://github.com/dull-bird/safapi.git
cd safapi

# Build the plugin-free macOS app bundle (dist/SafaPi.app)
./scripts/build-app.sh

# Install to /Applications/SafaPi.app and launch
python3 scripts/install-app.py
```

When prompted by macOS on first use:
1. Grant **Automation (Safari)** permission so SafaPi can read active tabs and run bounded page inspection.
2. Enable **Safari → Settings → Developer → Allow JavaScript from Apple Events** (needed for page content reading, highlights, and selection assist).
3. Grant **Accessibility** permission if you want window docking, resizing, and automatic Safari native Tab Group detection (`⌥⇧P` toggles the sidebar).
4. Local builds automatically pick any valid `Developer ID Application` or `Apple Development` certificate from your Keychain so macOS preserves Accessibility permission across updates (falling back to `-` ad-hoc if none is installed).

## Development & Tests

```bash
# Swift unit & WebKit integration tests
swift test

# JS page / markdown / ACP / prompt tests
npm ci --ignore-scripts && npm test

# Python packaging, UI copy, and asset integrity checks
python3 scripts/check-renderer-assets.py
python3 -m unittest discover -s Tests/Packaging -p 'test_*.py'

# Build & run headless self-tests on the app bundle
./scripts/build-app.sh
dist/SafaPi.app/Contents/MacOS/SafaPi --self-test
dist/SafaPi.app/Contents/MacOS/SafaPi --titlebar-self-test
dist/SafaPi.app/Contents/MacOS/SafaPi --gui-self-test
```

## License

[MIT](LICENSE)
