# Changelog

## 0.8.0

### Highlights
- **Open-Source Release**: Added MIT `LICENSE`, bilingual `README.md` / `README.zh-CN.md`, `CONTRIBUTING.md`, `SECURITY.md`, GitHub Actions CI & Pages workflows, and an interactive static homepage in `website/`.
- **Multi-Backend Architecture & Isolated Runtime Manager (AGY / Pi / ACP)**:
  - Decoupled frontend from Pi-only lock-in via `AgentBackendProtocol` (`.acp` and `.piRpc`) and `AgentBackendKind` (`.agy`, `.pi`, `.claude`, `.codex`, `.kimi`).
  - Added per-backend **Runtime Source** (`System CLI`, `SafaPi Managed Isolated Install` under `~/Library/Application Support/SafariPi/runtimes/`, or `Custom Path`) and one-click `Install / Update / Uninstall` in Settings (`AgentRuntimeManager`).
  - Added per-backend **Config Isolation** (`Shared Read-Only` vs `Isolated Profile` under `~/Library/Application Support/SafariPi/profiles/`).
  - Added automated release/privacy hygiene guardrails ([docs/privacy-and-release-hygiene.md](docs/privacy-and-release-hygiene.md), `Tests/Packaging/test_privacy_hygiene.py`, hardened `scripts/check-dmg.py`) ensuring zero personal info or credentials ever enter Git or DMGs.
  - Built-in ACP-to-RPC bridge (`Resources/safari-acp-runtime.mjs`) and private `0600` Unix-socket Safari MCP server (`Resources/safari-mcp-server.mjs`) with strict `session/request_permission` gating (no `--dangerously-skip-permissions`).
  - Defaults to `AGY` (`antigravity/gemini-4-neon`, `high`), while keeping `.pi` backend out-of-the-box compatible with any user-configured Pi model without private provider dependencies.
- **GitHub / SPA Settle & Proactive Summary Fix**:
  - Already-complete pages (`document.readyState === 'complete'`) now initialize as quiet in `Resources/safari-page.js` instead of falsely tripping the 1s settle wait, while ignoring noisy chrome mutations (`relative-time`, `tool-tip`, hovercards).
  - Reduced proactive settle wait to `1.0s` and ensured early exits or cancellations always clear transient `"正在等待页面稳定…"` status.
- **Webpage Selection Assist & Page Highlights Overhaul**:
  - Rewrote selection float pill (`π 加入 SafaPi`) using drag-deferred pointer tracking, document-space coordinates, dark mode adaptation, multi-line `getClientRects()`, and zero scroll rebuilds.
  - Fixed synthetic inline spacing and 3-tier quote matching in `highlights_set`, with non-overlapping margin annotations and click-to-reveal notes.
- **Transcript UX & Branding Polish**:
  - Added Copy / Quote / Collapse actions (`复制 / 引用 / 折叠`) to user message bubbles alongside assistant bubbles.
  - Hid automatic `body:*` page context chips in regular user chat bubbles while preserving explicit quotes and diagnostics view.
  - Updated assistant transcript labels from `Pi` to `SafaPi` and added tasteful emoji formatting guidance in system prompts.
- **Portable Public Search**:
  - `web_search` and `web_read` now support direct HTTPS calls via `EXA_API_KEY` / `BRAVE_API_KEY` as well as optional `SAFAPI_SEARCH_HELPER`.

## 0.7.4
- Native window focus tracking (`AXRaise`), multi-window following with manual lock, and grouped provider/model menus.

## 0.7.2 – 0.7.3
- Plugin-free default build (`WITH_SAFARI_EXTENSION=0`), retired scope archive preservation, and Apple Events bridge hardening.
