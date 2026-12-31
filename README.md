<p align="center">
  <img src="website/icon-256.png" width="96" height="96" alt="SafaPi">
</p>

<h1 align="center">SafaPi</h1>

<p align="center">
  <strong>Keep Safari's native speed. Give it a real AI platform.</strong><br>
  A plugin-free macOS SwiftUI workspace docked beside Safari — powered by pure Agent CLI translation, native Google A2UI v1.0 cards, Declarative JSON Site Packs, and the local coding CLIs you already use.
</p>

<p align="center">
  <a href="https://github.com/dull-bird/safapi/releases/download/v0.12.2/SafaPi-0.12.2-universal.dmg"><strong>Download macOS DMG (v0.12.2)</strong></a> ·
  <a href="https://dull-bird.github.io/safapi/">Homepage</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="SECURITY.md">Security</a>
</p>

---

## Why SafaPi

1. **Keep Safari's Native Foundation**: Safari delivers unmatched battery life on Apple Silicon, minimal RAM overhead, hardware-backed Apple Keychain & Passkeys, Private Relay, and seamless iCloud Tabs. You shouldn't have to abandon it for a multi-gigabyte Chromium/Electron browser just to get AI workflows.
2. **Fill Apple's Safari AI Gap Today**: Apple's built-in Safari AI experience has barely moved. SafaPi brings multi-turn reading intelligence, instant unfocused selection sync, verifiable paragraph citations, bilingual immersive translation, and safe form drafting directly alongside your tabs.
3. **100% Plugin-Free Native Architecture**: Zero `.appex` Safari web extension bundles, zero App Group containers, and zero browser extension store bottlenecks. Driven directly by SwiftUI, macOS Accessibility, Apple Events, and strict fail-closed MCP contracts.

---

## Screenshots & Workflows

<table>
  <thead>
    <tr>
      <th align="left" width="34%">Workflow &amp; How to Use</th>
      <th align="left" width="66%">Live Screenshot</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td valign="top">
        <strong>1. Pure Agent CLI Immersive Translate</strong><br><br>
        Viewport paragraphs stream first through a 3-worker warm ACP session pool using your local CLI (zero DeepL or Google Translate keys), matching your active chat model by default or using an explicit fast/cheap override.<br><br>
        <em>How to use:</em> Click <strong>Translate</strong> in the sidebar header and choose <strong>Bilingual Translate</strong> or <strong>Replace Original Text</strong> (or restore original anytime).
      </td>
      <td valign="top">
        <img src="website/media/shot-immersive-translate.jpg" width="100%" alt="Pure Agent CLI Immersive Translate running natively beside Safari">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>2. Unfocused Selection Sync &amp; Proactive Interactive Cards</strong><br><br>
        Highlight text in Safari without switching focus and see it stage immediately. Ask naturally to quiz yourself, compare choices, or draft a reply — SafaPi proactively renders clickable SwiftUI controls (powered under the hood by Google A2UI v1.0) with zero HTML/JS hacks.<br><br>
        <em>How to use:</em> Select any passage and talk naturally (e.g. <em>"Quiz me on this"</em> or <em>"Help me reply"</em>), or click a Site Pack card button like <strong>Study Card</strong> — no technical keywords needed.
      </td>
      <td valign="top">
        <img src="website/media/shot-selection-a2ui.jpg" width="100%" alt="Instant unfocused selection sync and native Google A2UI quiz card">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>3. YouTube &amp; Bilibili Chapters + Local Danmaku</strong><br><br>
        Clickable timestamp chapters, direct player seeking, caption/transcript inspection, and spoiler-free local Shadow DOM danmaku rendered only on your Mac.<br><br>
        <em>How to use:</em> Open a YouTube or Bilibili video, click <strong>Video Chapters</strong> or <strong>Danmaku</strong> presets, and click any returned timestamp to jump straight to that moment.
      </td>
      <td valign="top">
        <img src="website/media/shot-youtube-chapters.jpg" width="100%" alt="Timestamped video chapters and local AI danmaku">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>4. Safe Structured Form Drafting</strong><br><br>
        Inspects visible form fields and existing values before drafting text for human review; never submits forms, clicks Send, initiates payments, or touches password/OTP fields.<br><br>
        <em>How to use:</em> Open any form page and tell SafaPi what to draft into the visible fields, then review and submit manually in Safari.
      </td>
      <td valign="top">
        <img src="website/media/shot-form-draft.jpg" width="100%" alt="Safe structured form drafting without submitting">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>5. Declarative JSON Site Packs &amp; Settings</strong><br><br>
        8 bundled JSON packs active out of the box alongside custom user packs, per-backend CLI runtime &amp; profile isolation, and live EN/ZH interface switching.<br><br>
        <em>How to use:</em> Open Settings (gear icon) to inspect active packs under <code>~/Library/Application Support/SafariPi/SitePacks/</code>, configure CLIs, or switch UI language live.
      </td>
      <td valign="top">
        <img src="website/media/shot-site-packs.jpg" width="100%" alt="Declarative JSON Site Packs (8/8 active) and native Settings">
      </td>
    </tr>
  </tbody>
</table>

---

## Google A2UI v1.0: Proactive, Zero-Jargon Native UI

Ordinary users shouldn't have to know what "A2UI" is or ask for UI components by name. SafaPi embeds proactive `safari_a2ui` triggers directly into its system prompt, MCP/Pi tool contracts, and all **8 built-in Site Packs** so interactive cards appear automatically whenever clicking beats typing — powered under the hood by Google's open declarative **A2UI v1.0** protocol (`ChoicePicker`, `CheckBox`, `TextField`, `Slider`, `Tabs`, `Card`, `Button`) in native AppKit / SwiftUI with zero HTML or script injection:

- **Proactive When You Talk Naturally**: Highlight a passage and say *"Quiz me on this"*, *"Compare these approaches"*, *"Make a study checklist"*, or *"Draft a reply"* — the agent automatically renders clickable quizzes, stance/tone pickers, comparison tabs, or editable draft review cards, and sends your choices straight back into the conversation as structured JSON.
- **One-Click Site Pack Starter Cards**: Open an arXiv paper (`Study Card`) or LeetCode problem (`Coach Card`) and click the quick-action pill above the composer to configure focus areas, highlights, or spoiler-free hint depth right away.

---

## Highlights in v0.12.2

- **Calmer Session Bookmark Strip & Instant Hover Previews**: Eliminates duplicate header favicons across the title and reading-status rows, keeps the bookmark strip concise (up to 5 muted recent icons plus pinned bookmarks with crisp full-color hover/active states), and reveals an instant floating title + host card on hover without shifting layout.
- **Antigravity (`agy` 1.6.6+) `call_mcp_tool` Compatibility**: Supports Antigravity's deferred `call_mcp_tool` MCP dispatch (`ServerName: "safapi"` + allowlisted SafaPi tools) with clean tool-name/argument unwrapping while keeping foreign MCP servers, unknown tools, and spoofed shell calls strictly fail-closed.
- **Smart Context Continuation & Cross-Tab Pinning**: Clicking links or buttons from an active conversation into newly opened adjacent tabs or following links within the same tab now preserves your conversation context automatically — with one-click **Split New** to separate anytime, a **Pin** toggle to lock one conversation across arbitrary Safari tabs, and clean isolation when switching to unrelated pre-existing tabs.
- **Lightweight Session Bookmark Strip**: A compact single-row bookmark strip keeps pinned and recent site conversations right at your fingertips as scannable website favicons (expanding the active thread with its short name and linked-tab count). Clicking a bookmark switches the sidebar gently without stealing Safari focus, with one-click **Include Page** to merge the live tab into that thread or **Open Page** to jump Safari back.
- **Privacy-Safe Website Favicons Everywhere**: Host-keyed `SiteIconStore` with `0600` local 64×64 PNG caching (memory-only in ephemeral mode), page-declared HTTPS raster icon support, safe same-site redirects, and high-contrast monogram fallbacks — with zero third-party lookup services, zero cookies, and crisp site icons across the bookmark strip, header, history, reading card, and tabs list.
- **WeRead Web (`weread.qq.com`) On-Device Vision OCR & Full-Chapter Reading**: Reads Canvas-rendered book pages locally via macOS Apple Vision (`VNRecognizeTextRequest`) with zero extra permissions or extensions; automatically performs a bounded single-chapter scan (up to 20 spreads / 40 pages) on your first question or via the **Scan Chapter** chip, caches the full deduplicated chapter in memory, and restores your exact reading page.
- **On-Page Canvas Highlights & Auto-Clear on Page Flip**: Draws local read-only highlights, underlines, outer-margin badges, and plain-text note tooltips at exact sentence coordinates directly over WeRead book pages (plus clickable `safari_locate` citations), automatically clearing stale overlays whenever you turn a page or switch chapters.
- **Tab-Bound Workspace Folders & Derived Tab Inheritance**: Bind a local folder per conversation/tab right from the bar (Finder reveal, Join recent workspace, Detach tab, Unbind). Derived Safari tabs opened via agent actions, adjacent same-window clicks, or native Tab Groups inherit the binding automatically across restarts.
- **Fail-Closed Workspace Tools & ACP Routing**: Adds 7 bounded `workspace_*` tools while keeping unbound chats at zero local filesystem or shell permissions; inside an explicitly bound folder, POSIX `realpath`/`lstat` containment protects against escapes, write/edit actions follow **Browser Control**, and Trash deletion / shell commands always pause for inline confirmation across both Pi and ACP backends.
- **Multimodal Local File Attachments**: Paste (`⌘V`), drag-drop, or pick images, video (keyframe sampling), audio, PDF text, and code/files cleanly — in-workspace files are referenced in place without copying, while external files stage privately under `~/Library/Application Support/SafariPi/attachments/<scopeID>/` with `<attached_files>` context and native image/audio blocks.

- **Pure Agent CLI Immersive Translate**: Viewport-first parallel translation directly inside Safari (`safari_translate_page`) powered exclusively by your local Agent CLI with a warm 3-worker ACP session pool — zero external DeepL or Google Translate API keys. Defaults to matching your active chat model (`Follow Chat Model`), with one-click `Auto (Fastest/Cheapest)` or explicit model overrides.
- **2-Mode Permission Control & Safe Browser Operations**: Switch anytime right from the composer bar between **Ask Only** (read-only Q&A and interactive choice cards) and **Browser Control** (default — highlights, translation, scrolling, form drafting, console URL navigation via `safari_navigate_tab`, and safe menu/filter/pagination clicking via `safari_click_element`), while hard-blocking payments, deletions, passwords, and non-search submits.
- **Persistent One-Click Page Highlight Chip**: Compatible webpages always show **Highlight Page** (and **Clear Highlights** once marked) right above the composer so you can annotate takeaways on the page in one click.
- **Unfocused Selection Sync & Isolated History**: Highlight passages inside Safari without moving focus and watch them stage immediately. Reopening a history conversation or closed tab restores the exact URL automatically and isolates context strictly per tab / Safari native Tab Group.
- **Native Performance & Inline Thinking State**: Optimistic non-blocking SwiftUI interactions eliminate UI click lag. An inline **"Thinking…"** indicator sits directly beneath your message inside the transcript and vanishes the instant reply text streams.
- **Declarative JSON Site Packs + Google A2UI v1.0**: 8 schema-validated bundled packs (`GitHub`, `arXiv / PDF`, `LeetCode`, `YouTube`, `Bilibili`, `Docs`, `Forums`, `Longform News`) plus user custom packs under `~/Library/Application Support/SafariPi/SitePacks/`. Agents render native SwiftUI Study Cards, Quizzes, and Coaches — zero arbitrary JS.
- **Full-Stack Bilingual Localization (`English` / `简体中文` / `System Default`)**: Live-switchable across macOS menus, docked sidebar, Settings, A2UI surfaces, webpage highlights/danmaku overlays, and explicit response-language backend directives.
- **Local Markdown & KaTeX**: Bundled offline `marked` + `KaTeX` + 20 WOFF2 fonts verified by SHA-256, cross-turn text selection, right-edge turn navigation rail, and symmetric Copy / Quote / Collapse actions.

---

## Supported Local Agent CLIs

Bring the subscriptions or API credentials you already run in terminal. Configure each backend independently with **System CLI**, **SafaPi Managed Isolated Install** (`npm --prefix` under `~/Library/Application Support/SafariPi/runtimes/<backend>/`), or **Custom Path**, alongside **Shared Read-Only** vs **Fully Isolated Config Profiles**.

| Backend | Protocol | CLI Executables Detected | Default Behavior |
| --- | --- | --- | --- |
| **Antigravity (AGY)** *(default)* | ACP + 0600 Unix MCP | `agy` (`acp --stdio`) | Defaults to `antigravity/gemini-4-neon` (`high`) |
| **Pi** | Isolated Pi RPC Runtime | `pi` | Uses your configured Pi default model |
| **Claude Code** | ACP + 0600 Unix MCP | `claude-code-acp`, `claude-agent-acp` | Uses backend default |
| **Codex** | ACP + 0600 Unix MCP | `codex-acp` | Uses backend default |
| **Kimi CLI** | ACP + 0600 Unix MCP | `kimi` (`acp`) | Uses backend default |

---

## Fail-Closed Security Boundaries

- **Never** passes `--dangerously-skip-permissions` to ACP subprocesses. JSON-RPC `session/request_permission` allows only SafaPi's scoped `mcp_safapi_*` / `mcp__safapi__*` tools and verified `call_mcp_tool` calls targeting `ServerName: "safapi"`, allows bounded in-workspace read/write only when a user explicitly binds a folder, and routes execute/delete tool calls to inline user confirmation.
- **Zero local filesystem or shell access in unbound chats** (apart from read-only access to the active scope's staged attachments); even inside an explicitly **bound** workspace folder, POSIX `realpath`/`lstat` containment blocks traversal and escaping symlinks, `workspace_delete` (Trash) and `workspace_run_command` always require inline confirmation, and no arbitrary JavaScript executes outside bounded DOM tools gated by **Ask Only** / **Browser Control**.
- **Never** auto-submits non-search forms, clicks Send on email/chat, clicks purchase/payment/delete/terminate controls, writes to password/OTP/card inputs, or closes personal browser tabs.
- **Never** mutates your global `~/.pi/agent/settings.json` or `~/.pi/agent/auth.json`.
- **Never** bundles API keys, personal tokens, accounts, or telemetry in public releases.

---

## Quick Start (Universal DMG or Source)

### Option 1: Install Universal DMG (macOS 14+, Apple Silicon & Intel)

1. Download [**SafaPi-0.12.2-universal.dmg**](https://github.com/dull-bird/safapi/releases/download/v0.12.2/SafaPi-0.12.2-universal.dmg) from [Releases](https://github.com/dull-bird/safapi/releases/tag/v0.12.2).
2. Drag `SafaPi.app` into `/Applications`.
3. Public open-source builds are strictly **ad-hoc signed** (`Signature=adhoc`) without Apple notarization — clear the macOS quarantine attribute once in Terminal before first launch:

```bash
xattr -cr /Applications/SafaPi.app
```

### Option 2: Build from Source

Requires macOS 14.0+, Xcode / Swift 6 toolchain, and Node.js 20+ (22 LTS recommended):

```bash
git clone https://github.com/dull-bird/safapi.git
cd safapi

# Build the plugin-free macOS app bundle (dist/SafaPi.app)
./scripts/build-app.sh

# Install to /Applications/SafaPi.app and launch
python3 scripts/install-app.py
```

### First-Launch macOS Permissions

1. **Automation → Safari**: Allows active tab metadata & bounded snapshot inspection.
2. **Safari → Settings → Developer → Allow JavaScript from Apple Events**: Enables page reading, viewport translation, CSS highlights, and selection pills.
3. **Accessibility**: Enables native side-by-side window docking, resizing, and automatic Safari native Tab Group detection (`⌥⇧P` toggles the sidebar).

Optional direct web search tools (`web_search` / `web_read`): configure `EXA_API_KEY` and/or `BRAVE_API_KEY` (or custom `SAFAPI_SEARCH_HELPER`).

---

## Development & Verification

```bash
# Swift core & AppKit/WebKit tests
swift test

# Browser JS page, translation, ACP & prompt tests
npm ci --ignore-scripts && npm test

# Website script syntax & renderer/packaging hygiene checks
node --check website/app.js
python3 scripts/check-renderer-assets.py
python3 -m unittest discover -s Tests/Packaging -p 'test_*.py'

# Build ad-hoc public universal DMG and verify payload
SIGN_IDENTITY=- ./scripts/package-dmg.sh
python3 scripts/check-dmg.py dist/SafaPi-0.12.2-universal.dmg
dist/SafaPi.app/Contents/MacOS/SafaPi --self-test
```

---

## References & Acknowledgments

### Protocols, References & Inspirations

- [**A2UI (`a2ui-project/a2ui`)**](https://github.com/a2ui-project/a2ui) — Google's open declarative Agent-to-User Interface (`v1.0`) specification behind SafaPi's native SwiftUI interactive cards.
- [**vCaptions / `IndieKKY/bilibili-subtitle`**](https://github.com/IndieKKY/bilibili-subtitle) *(MIT)* — Public predecessor of vCaptions (reviewed commit `2b09b34483c98715eeed1f3d2fb60e85b87e99ac`) that informed and was adapted for SafaPi's Bilibili metadata -> part -> subtitle track -> timed caption flow (full notice in [`Resources/third-party-notices.txt`](Resources/third-party-notices.txt)).
- [**Agent Client Protocol (`agentclientprotocol/agent-client-protocol`)**](https://github.com/agentclientprotocol/agent-client-protocol) & official adapters ([`claude-agent-acp`](https://github.com/agentclientprotocol/claude-agent-acp), [`codex-acp`](https://github.com/agentclientprotocol/codex-acp)) — Standard ACP protocol powering SafaPi's local CLI bridge.
- [**Model Context Protocol (`modelcontextprotocol/modelcontextprotocol`)**](https://github.com/modelcontextprotocol/modelcontextprotocol) — JSON-RPC tool contract powering SafaPi's private `0600` Unix-socket Safari MCP server.
- [**Pi (`earendil-works/pi`)**](https://github.com/earendil-works/pi) *(formerly `badlogic/pi-mono`)* — Minimalist local coding agent runtime (`@earendil-works/pi-coding-agent`) supported via isolated RPC.
- [**Kimi Code CLI (`MoonshotAI/kimi-code`)**](https://github.com/MoonshotAI/kimi-code) — Supported local ACP CLI backend (`@moonshot-ai/kimi-code`).
- [**Immersive Translate (`immersive-translate/immersive-translate`)**](https://github.com/immersive-translate/immersive-translate) — UX inspiration for paragraph-level bilingual and in-place webpage translation (independently implemented in SafaPi via pure local Agent CLI).

### Bundled Open-Source Libraries & Test Tooling

- [**Marked (`markedjs/marked`)**](https://github.com/markedjs/marked) `18.2.0` *(MIT)* — Offline Markdown lexer bundled in `Resources/Markdown/`.
- [**KaTeX (`KaTeX/KaTeX`)**](https://github.com/KaTeX/KaTeX) `0.19.1` *(MIT)* — Offline TeX math renderer & 20 local WOFF2 fonts bundled in `Resources/Markdown/`.
- [**jsdom (`jsdom/jsdom`)**](https://github.com/jsdom/jsdom) `26.1.0` *(MIT)* — Browser DOM test harness (`Tests/Browser/`).

For complete upstream license notices and asset SHA-256 verification details, see [`Resources/third-party-notices.txt`](Resources/third-party-notices.txt) and [`Resources/Markdown/README.md`](Resources/Markdown/README.md).

## License

[MIT](LICENSE)
