# Changelog

## 0.12.2

### Improvements
- **Calmer Session Bookmark Strip & Instant Hover Title Cards**:
  - Eliminated triple-stacked duplicate website logos across the header: the horizontal bookmark strip is now the single site-icon switcher, the conversation bar shows clean typography (retaining a subtle icon for native Safari Tab Groups), and the reading status row uses a quiet semantic status dot instead of repeating the site logo.
  - Reduced horizontal visual clutter by capping unpinned recent items in the strip to 5 compact uniform chips (`26×22pt`), softening inactive icons (low saturation and muted opacity) until hovered, and highlighting the active session with a crisp accent pill and bottom indicator bar.
  - Added an instant, zero-layout-shift floating hover preview card directly beneath any hovered icon in the strip (showing full conversation title, domain/tab group, message count, and relative time, clamped within sidebar bounds and backed by `acceptsMouseMovedEvents = true` for reliable hover even when docked beside Safari).

## 0.12.1

### Fixes
- **Antigravity (`agy` 1.6.6+) MCP Browser Control Compatibility**:
  - Updated the ACP permission gate in `safari-acp-runtime.mjs` to support Antigravity's deferred `call_mcp_tool` dispatcher (`kind: "execute"`, `ServerName: "safapi"`, `ToolName: "<audited SafaPi tool>"`), resolving the bug where all SafaPi browser-control, inspection, highlight, translate, and search tools were rejected as unauthorized `call_mcp_tool` calls.
  - Preserved strict fail-closed security: foreign MCP servers (`ServerName !== "safapi"`), unknown tools, suspicious shell-command fields, and title-spoofed commands remain hard-denied even when a workspace folder is bound.
  - Unwrapped `call_mcp_tool` tool names and arguments for clean localized activity labels in the sidebar, suppressed internal `~/.gemini/antigravity-cli/mcp/safapi/*.json` schema reads from noisy tool-call UI rows, avoided empty `tool_execution_update` frames on `pending` status updates, and aligned `safari-mcp-server.mjs` IPC timeouts for interactive workspace confirmations (`185s`).

## 0.12.0

### Highlights
- **Smart Context Continuation & Cross-Tab Pinning**:
  - Automatically carries your active conversation context when clicking buttons/links into adjacent newly opened Safari tabs (`target="_blank"` / `⌘+Click`) or navigating links in-place within the same tab — without requiring a bound local workspace folder and without accidentally merging unrelated pre-existing tabs or blank start pages.
  - Shows a lightweight continuation indicator with one-click **Split New / 拆为新对话** to fork the new page into an independent thread anytime, plus a one-click **Pin Chat / 固定对话** toggle in the top strip to keep the current conversation locked across arbitrary Safari tab switches while still reading each live page.
- **Lightweight Session Bookmark Strip**:
  - Adds a compact single-row bookmark strip at the top of the sidebar: the active thread expands gently to show its website favicon and short site name (with linked-tab count badge), while pinned bookmarks and recent conversations stay scannable as compact website icons with rich hover tooltips.
  - Clicking a bookmark or history item switches the sidebar conversation gently without yanking Safari's active tab away, offering one-click **Include Page / 并入当前页** (merge the live Safari page into that historical context) and **Open Page / 切到原网页** (focus or reopen the original tab in Safari), plus persistent bookmark pinning (`pinnedBookmarkIDs`) and right-click management.
- **Privacy-Safe Website Favicons Across the Entire UI**:
  - Adds a host-keyed `SiteIconStore` with `0600` local 64×64 PNG thumbnail caching (strictly memory-only in ephemeral mode), page-declared HTTPS raster `<link>` icon discovery (`favicon_candidates`), safe same-site HTTPS redirects, and deterministic light/dark monogram fallbacks — while still blocking third-party icon lookup APIs, cookies, Referer headers, SVGs, and sensitive/local pages.
  - Displays crisp website favicons consistently across the Session Bookmark Strip, Topic Bar, Reading Companion Card, History Popover, and Safari Tabs Popover.

## 0.11.0

### Highlights
- **WeRead Web (`weread.qq.com`) Canvas Book Reader Support via On-Device Apple Vision OCR**:
  - Reads visible WeRead `<canvas>` book surfaces (compositing resolved CSS page background color so both Light and Dark themes render cleanly) with native macOS `Vision` (`VNRecognizeTextRequest`), requiring zero extra macOS permissions, zero browser extensions, and zero cloud OCR uploads.
  - Reconstructs dual-page horizontal spreads and vertical scroll pages into ordered Chinese/English paragraphs with per-character canvas-local CSS bounding boxes, while gracefully degrading on cross-origin tainted canvases.
- **Default Bounded Full-Chapter Scanning & Chapter Buffer**:
  - In **Browser Control** mode, asking a question in a new WeRead chapter (or clicking the **Scan Chapter / 通读本章** quick chip) automatically scans the full active chapter (up to 20 spreads / 40 pages, bounded strictly by `.readerCatalog_list_item_selected` chapter boundaries), pipelines background Vision OCR while turning pages/scrolling, and automatically restores your exact starting page.
  - Caches every scanned spread and the deduplicated full chapter text in memory so follow-up questions, chapter summaries, quizzes, and page highlights are instant within the chapter; in **Ask Only** mode, reads only the visible screen without turning pages.
- **On-Page Canvas Coordinate Highlights & Auto-Clear on Page Flip**:
  - Extends `safari_highlight_page` and clickable `safari_locate` citations to draw translucent highlighter bands, bottom underlines, outer-margin badges (left margin for left page, right margin for right page), and plain-text note tooltips directly over WeRead `<canvas>` sentences without polluting WeRead cloud notes.
  - Automatically validates pixel fingerprints and clears local Canvas highlights the moment you turn a page, change chapters, or resize the window.

## 0.10.0

### Highlights
- **Tab-Bound Local Workspace Folders & Derived Tab Inheritance**:
  - Bind a local folder per conversation/tab right from the conversation bar (with Finder reveal, Join recent workspace, Detach current tab, and Unbind), persisted across restarts.
  - Automatically inherits workspace bindings onto derived Safari tabs opened via agent `open_url` / `click_element`, same-window adjacent new tabs, or native Safari Tab Groups, and injects `[SafaPi Workspace: ...]` awareness into model context.
- **Fail-Closed Workspace Tools & Unified Pi / ACP Routing**:
  - Adds 7 bounded `workspace_*` tools (30 tools total). Unbound chats retain zero local filesystem or shell permissions (except read-only access to the active scope's staged attachments).
  - Explicitly bound folders enforce POSIX `realpath` + `lstat` containment blocking traversal, escaping symlinks, and forbidden system roots: `workspace_list` / `workspace_read` / `workspace_search` run in both **Ask Only** and **Browser Control**, `workspace_write` / `workspace_edit` require **Browser Control**, and `workspace_delete` (moves to Trash) + `workspace_run_command` always pause for inline confirmation.
  - Routes per-scope `activeWorkspaceCwd` across ACP sessions without affecting background translation/reading tasks, enforces fail-closed `fs/read_text_file` & `fs/write_text_file` boundaries, and forwards execute/delete `session/request_permission` prompts to inline host confirmation cards.
- **Multimodal Local File Attachments**:
  - Paste (`⌘V`), drag-drop, or pick (`+` menu) images, video (duration + 4-keyframe sampling), audio, PDF (text extraction), code/text previews, and generic files.
  - Files inside the bound workspace are referenced in place without copying; external files are staged privately under `~/Library/Application Support/SafariPi/attachments/<scopeID>/` (`0700`/`0600`) and cleaned up on scope deletion.
  - Serializes `<attached_files>` context alongside native image/audio blocks with ACP capability checks and automatic text fallback.

## 0.9.0

### Highlights
- **Pure Agent CLI Immersive Translate**:
  - Viewport-first bilingual / replacement translation directly inside Safari (`safari_translate_page`) powered exclusively by your local Agent CLI — zero DeepL, Google Translate, or third-party API keys.
  - 3-worker parallel pipeline backed by a warm ACP session pool for sub-second first-paragraph paint while scrolling natively.
  - Defaults translation model to **Follow Active Chat Model** (`follow`), with one-click **Auto (Fastest / Cheapest)** (`auto`) and explicit model overrides in both the Translate menu and Settings.
- **History & Closed-Tab Recovery with Strict Context Isolation**:
  - Opening any entry in History or the Tabs popover automatically restores closed URLs in Safari and isolates page context per tab / native Tab Group so a previous tab never leaks into a fresh conversation.
- **Unfocused Selection Sync & Native Responsiveness**:
  - Selecting text in Safari automatically stages quotes in the sidebar without switching focus.
  - Eliminated UI click lag across toolbar menus, backend switching, and composer actions via optimistic state updates and non-blocking async orchestration.
  - Moved the inline **"Thinking…"** indicator directly beneath the user's message inside the transcript, vanishing the instant streamed reply text begins.
- **Declarative JSON Site Packs & Bilingual Google A2UI v1.0**:
  - Added 8 bundled schema-validated JSON Site Packs (`GitHub`, `arXiv / PDF`, `LeetCode`, `YouTube`, `Bilibili`, `Technical Docs`, `Developer Forums`, `Longform News`) plus hot-loading user packs under `~/Library/Application Support/SafariPi/SitePacks/`.
  - Native SwiftUI Google A2UI v1.0 Study Cards, Quiz Cards, and Algorithm Coaches with full English & Chinese (`a2uiSurfaceEn`) definitions.
- **Complete Full-Stack Localization (`English` / `简体中文` / `System Default`)**:
  - Synchronized localization across the macOS menu bar, menu bar extra, docked sidebar, Settings (tilde-abbreviated binary paths), Site Packs, A2UI surfaces, webpage highlights/danmaku overlays, and explicit per-turn UI language directives to backends.
- **Liquid Glass Branding & Launch Homepage**:
  - Redesigned `SafaPi` macOS Liquid Glass icon (`website/icon-256.png`, `website/icon-512.png`, `website/favicon.svg`, bundled `.icns`).
  - Rebuilt the homepage (`website/`) in an Obsidian Dark / Porcelain Light editorial layout featuring the 90s launch film, 5 interactive Retina captures, and `v0.9.0` universal DMG distribution.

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
  - Added live-switchable **English / 简体中文 / System Default** interface localization across the SwiftUI sidebar, Settings, offline `WKWebView` transcript, webpage selection pill, highlights overlay, and intro prompts, alongside streamlined 4-card Settings, Safari-matched favicon backing, and non-blocking backend switching.
- **Portable Public Search**:
  - `web_search` and `web_read` now support direct HTTPS calls via `EXA_API_KEY` / `BRAVE_API_KEY` as well as optional `SAFAPI_SEARCH_HELPER`.

## 0.7.4
- Native window focus tracking (`AXRaise`), multi-window following with manual lock, and grouped provider/model menus.

## 0.7.2 – 0.7.3
- Plugin-free default build (`WITH_SAFARI_EXTENSION=0`), retired scope archive preservation, and Apple Events bridge hardening.
