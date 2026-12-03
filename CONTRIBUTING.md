# Contributing to SafaPi

Thank you for helping improve SafaPi!

## Project Structure

- `Sources/SafariPiCore/`: Platform-agnostic Swift library (backend descriptors, transcript models, browser/privacy policies, history archive, identity normalization).
- `Sources/SafariPiApp/`: macOS SwiftUI / AppKit companion app, Safari Apple Events bridge, dock/window tracker, and runtime clients.
- `Resources/`: Browser page script (`safari-page.js`), local Markdown + KaTeX renderer (`Markdown/`), ACP runtime & MCP server, Pi RPC bridge, and system prompts.
- `Extension/`: Optional research-only Safari Web Extension (disabled in default builds).
- `website/`: Static GitHub Pages homepage.
- `Tests/`: Swift Testing (`SafariPiCoreTests`, `SafariPiAppTests`), Node `node:test` browser/runtime tests (`Tests/Browser/`), and Python packaging/UI policy checks (`Tests/Packaging/`).

## Ground Rules for PRs

1. **Keep default builds plugin-free**: `WITH_SAFARI_EXTENSION=0` must stay the default, with no `pluginkit` usage or mandatory `.appex`.
2. **Never bypass subprocess permission gates**: Never add `--dangerously-skip-permissions` or auto-approve non-SafaPi MCP tools.
3. **Preserve offline asset verification**: Any change inside `Resources/Markdown/` must update `Resources/Markdown/manifest.json` so `python3 scripts/check-renderer-assets.py` passes.
4. **Keep UI typography checks green**: Avoid middle dots (`·`, `•`) inside `Sources/SafariPiApp/*.swift` and `Sources/SafariPiCore/*.swift`; `Tests/Packaging/test_ui_copy.py` verifies UI copy constraints.
5. **Privacy & Release Hygiene (Mandatory)**: Never commit macOS user home paths (`$HOME/`), personal usernames/handles, private repos/domains, Apple Team IDs, API keys, OAuth caches, or pre-installed runtime binaries into Git or release DMGs. See [Privacy & Release Hygiene](docs/privacy-and-release-hygiene.md).
6. **Run tests before opening a PR**:
   - `swift test`
   - `npm test`
   - `python3 scripts/check-renderer-assets.py`
   - `python3 -m unittest discover -s Tests/Packaging -p 'test_*.py'`
   - Before releasing a DMG: `./scripts/package-dmg.sh && python3 scripts/check-dmg.py dist/SafaPi-$(<VERSION)-universal.dmg`
