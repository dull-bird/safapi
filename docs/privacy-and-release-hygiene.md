# Privacy & Release Hygiene Rules (Mandatory for Developers and Agents)

SafaPi is designed to run on a user's personal Mac and connect to their existing terminal/coding agent CLIs. **Zero personal data, credentials, private URLs, or local state may ever enter the Git repository, homepage (`website/`), `.app` bundle, or `.dmg` release artifacts.**

---

## 1. Never Commit Personal Info, Credentials, or Internal Infrastructure

1. **No absolute home paths**: Never commit macOS absolute home paths (`~` expanded to your local username directory) anywhere in source, scripts, tests, docs, or `website/`. Always construct paths dynamically with `FileManager.default.homeDirectoryForCurrentUser`, `os.homedir()`, or `Path.home()`.
2. **No personal identifiers or private demos**: Never use personal usernames/handles, personal GitHub repos, private API/worker hostnames, personal notes, or Apple Developer Team IDs in code comments, UI copy, screenshots, homepage demos, or unit tests. Use neutral RFC 2606 domains (`example.com`, `example.org`) or well-known public OSS examples (`apple/swift-collections`, etc.) in examples and tests.
3. **No secrets or credential caches**: Never commit `.env*`, API keys, OAuth tokens, `auth.json`, `settings.json`, `models-store.json`, cookies, or private provider source files.

---

## 2. Never Bundle User State or Pre-Logged Agent Runtimes into `.app` / `.dmg`

1. **`dist/SafaPi.app` and `dist/SafaPi-*.dmg` must remain sterile**:
   - Never bundle `~/.pi/`, `~/Library/Application Support/SafariPi/runtimes/`, `~/Library/Application Support/SafariPi/profiles/`, `sessions/`, `conversations/`, or `Backups/` inside the `.app` bundle or DMG image.
   - Users choose on their own machine between **System CLI**, **SafaPi Managed Isolated Install** (installed locally on the user's Mac into `~/Library/Application Support/SafariPi/runtimes/<backend>` via `npm install --prefix`, never `npm -g`), or **Custom Binary Path**.
2. **Config & Auth Isolation**:
   - **Shared Read-Only mode** reads existing system CLI credentials strictly read-only and never modifies `~/.pi/agent/settings.json` or `~/.pi/agent/auth.json`.
   - **Isolated Profile mode** redirects backend config/auth environment variables (`PI_CODING_AGENT_DIR`, `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `KIMI_SHARE_DIR`, `XDG_*_HOME`) into `~/Library/Application Support/SafariPi/profiles/<backend>/` so user credentials remain completely separated.
3. **`scripts/build-app.sh` code signing**:
   - Local builds automatically look up the developer's valid Keychain `Developer ID Application` or `Apple Development` certificate dynamically via `security find-identity` (never hardcoded into scripts) so macOS TCC Accessibility / Automation permissions persist across app updates; CI or machines without a certificate fall back cleanly to `-` (ad-hoc).

---

## 3. Mandatory Pre-Commit & Pre-Release Verification

Before committing, tagging, or distributing a DMG/archive:

```bash
# Check source, docs, website, and .gitignore for personal paths, handles, Team IDs, and secrets
python3 -m unittest discover -s Tests/Packaging -p 'test_*.py' -v

# Build universal app + DMG and verify zero leaked runtime/auth/profile files inside the mounted DMG
./scripts/package-dmg.sh
python3 scripts/check-dmg.py dist/SafaPi-$(<VERSION)-universal.dmg
```

Any failure in `Tests/Packaging/test_privacy_hygiene.py` or `scripts/check-dmg.py` must block release until resolved.
